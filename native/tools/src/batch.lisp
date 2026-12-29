;;;; batch.lisp --- scheduling one assistant step's tool calls
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/tool-calls.ts) and
;;;; @deepseek-ai/dsh-tools (src/batch.ts).  The scheduler lived in
;;;; EIKONAL.HARNESS.CORE.AGENT-LOOP until the 0.2.1-rc.3 pass: a batch is the tool
;;;; layer's unit of work, and an executor owns it, so it moved here with the pool
;;;; it dispatches on.
;;;;
;;;; Exclusive calls form barriers; parallel calls run as one overlapping group and
;;;; are reclassified before each start.  Their bodies overlap on the pool's
;;;; workers, while dispatch, policy, results, and result context all stay in MODEL
;;;; order.  Abort records synthetic error results for the calls it skipped so
;;;; replay stays valid, and a terminal failure preserves the already-recorded
;;;; `tool/call' events without fabricating results.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The pool is this system's own, not the runtime's
;;;;     The original reaches the platform's async functions and lets them overlap
;;;;     on the event loop; this port hands each dispatch to a worker of its own
;;;;     pool (see dispatch-pool.lisp) and drains the group one settled dispatch at
;;;;     a time.  What stays untouched is the part the ordering rules are about: a
;;;;     call is appended and prepared on the calling thread, its commit is
;;;;     %COMMIT-SETTLED's head-of-line cursor, and a later call reclassified to
;;;;     exclusive still ends the group.  So `tool/call' and `tool/result' rows are
;;;;     written in model order whatever order the bodies settle in, and an
;;;;     exclusive barrier is a barrier.
;;;;
;;;;   `maxParallelToolCalls' bounds a group, and only a parallel one
;;;;     The cap is read per group through the pool's LIMIT thunk — an exclusive
;;;;     barrier is one call and reads nothing.  A group with no pool, or a cap of
;;;;     one, dispatches on the calling thread, which is the one-lane shape this
;;;;     file had before the pool existed and is still what a deployment that sets
;;;;     the cap to one asks for.
;;;;
;;;;   The scheduler-failure bookkeeping survives as a drain
;;;;     `schedulerFailure ??= …' plus `Promise.allSettled(inFlight.values())'
;;;;     exist to rethrow the FIRST failure after every concurrently started
;;;;     dispatch has settled, fabricating no results.  The same rule is here: on
;;;;     the first failure every other in-flight dispatch is still drained, no
;;;;     further result is committed, and the first failure is re-signalled.  The
;;;;     started calls keep their `tool/call' rows and get no results.
;;;;
;;;;   `parseArguments' is `json-parse'
;;;;     Invalid JSON is kept as the raw text and an empty input maps to the empty
;;;;     object, which is what the model's `{}' is here.
;;;;
;;;;   The aborted result names `"AbortError"' literally
;;;;     Upstream spells the name and the code as literals at that one site; the
;;;;     port keeps the name literal and takes the code from the registry's own
;;;;     export, so the two cannot drift.
;;;;
;;;;   The entry point still takes the loop context
;;;;     Upstream passes the Agent and a batch input; this port's caller is the
;;;;     agent loop, which names the initiator Agent and the Session the run
;;;;     belongs to.  Resolving them here keeps the durable rows and the registry
;;;;     lookup in one place; the executor seam above this function is what will
;;;;     eventually hand them in.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Durable rows
;;; ---------------------------------------------------------------------------

(defun %append-tool-call (session turn step block)
  "Append a started call and answer the event seq its result must cite."
  (event-seq (session-append
              session
              (make-tool-call-event
               :turn turn :step step
               :call-id (content-block-id block)
               :name (content-block-name block)
               :arguments (content-block-arguments block)))))

(defun %append-tool-result (session turn step block result call-seq)
  "Append a model-ordered result linked to its call event.

RESULT is the typed TOOL-RESULT this consumer converted once; the durable event
still carries the same wire fields."
  (let ((data (append (list :turn turn :step step
                            :message (create-tool-result-message
                                      (content-block-id block)
                                      (tool-result-content result)
                                      (tool-result-is-error-p result)))
                      (when (tool-result-error-info result)
                        (list :error (tool-result-error-info result)))
                      ;; The tool's private presentation payload (e.g. a
                      ;; result-time diff), persisted so a UI bridge can
                      ;; reproduce the card on replay.  Presence, not truth:
                      ;; JSON `false' is a legitimate payload.
                      (when (tool-result-meta-present-p result)
                        (list :meta (tool-result-meta result))))))
    (session-append session
                    (make-message-envelope-event
                     'tool-result-event :tool/result data
                     :surface-op :append
                     :source-event-seqs (vector call-seq)))))

(defun %append-skipped-tool-call (session turn step block)
  "Append the durable call/result pair for a model call skipped after cancellation."
  (let ((call-seq (%append-tool-call session turn step block)))
    (%append-tool-result
     session turn step block
     (tool-result-from-plist
      (list :content (vector (list :type :text
                                   :text "Error: tool call aborted before dispatch"))
            :is-error t
            :error (list :message "tool call aborted before dispatch"
                         :info (list :name "AbortError"
                                     :code +tool-aborted-before-dispatch+))))
     call-seq)))

;;; ---------------------------------------------------------------------------
;;; Arguments
;;; ---------------------------------------------------------------------------

(defun %parse-arguments (raw)
  "Parse model arguments, preserving invalid JSON as text and mapping empty input to `{}'."
  (if (and (stringp raw) (plusp (length raw)))
      (handler-case (eikonal.harness.util.json:json-parse raw)
        (error () raw))
      eikonal.harness.util.json:+empty-object+))

;;; ---------------------------------------------------------------------------
;;; The settled slot
;;; ---------------------------------------------------------------------------

(defun %slot-stage (prepared)
  "One PREPARE answer as what the scheduler holds until the call is settled.

`:NEEDS-DISPATCH' is T only for the `:DISPATCH' kind, whose result the registry
has not produced yet — that is the call a worker runs.  The other two kinds
already carry the result the registry settled, and `:NEEDS-POST' records whether
that result still owes the post-execute stage, which is the original's
`outcome.kind === 'post-result'`."
  (let ((kind (tool-stage-kind prepared)))
    (case kind
      (:dispatch (list :exec (tool-stage-exec prepared) :needs-dispatch t))
      (:post-result (list :exec (tool-stage-exec prepared)
                          :result (tool-stage-result prepared)
                          :needs-post t))
      (:final-result (list :exec (tool-stage-exec prepared)
                           :result (tool-stage-result prepared)
                           :needs-post nil))
      (t (assert-never kind "tool-call scheduler prepare result")))))

(defun %slot-dispatched (stage outcome)
  "STAGE with the dispatch OUTCOME the worker produced folded into it.

`:NEEDS-POST' comes from the outcome's own kind, so a registry that answered
`post-result' still owes the post-execute stage and one that answered
`final-result' does not."
  (list :exec (getf stage :exec)
        :result (tool-stage-result outcome)
        :needs-post (eq (tool-stage-kind outcome) :post-result)))

(defun %body-elapsed-ms (start)
  "Milliseconds since START on the internal real-time clock."
  (round (* 1000 (- (get-internal-real-time) start))
         internal-time-units-per-second))

(defun %commit-settled (session turn step group slots committed call-seqs
                        durations finalize finish accept-context concluded)
  "Commit every settled call from COMMITTED onward, in model order.

Answers the new committed count and whether any committed result concluded the
turn.  COMMITTED advances only across contiguous slots, so an unsettled earlier
call holds every later result back — the head-of-line rule that makes a pool whose
bodies finish out of order still write its results in model order."
  (loop
    (when (>= committed (length group)) (return))
    (let ((slot (aref slots committed)))
      (unless slot (return))
      (let* ((call (nth committed group))
             (raw (if (getf slot :needs-post)
                      (funcall finalize (getf slot :exec) (getf slot :result))
                      (funcall finish (getf slot :exec) (getf slot :result))))
             ;; One typed view per settled call: every read below names a field
             ;; instead of repeating the wire key.
             (result (tool-result-from-plist raw))
             (duration (and durations (aref durations committed))))
        (when duration
          (let ((block (getf call :block)))
            (session-append session :tool/timing
                            (list :turn turn :step step
                                  :call-id (content-block-id block)
                                  :name (content-block-name block)
                                  :duration-ms duration))))
        (%append-tool-result session turn step (getf call :block) result
                             (aref call-seqs committed))
        ;; A result with no contexts is the common case; NIL coerces to the
        ;; empty list, so there is no special case here.
        (dolist (context (coerce (tool-result-additional-contexts result) 'list))
          (funcall accept-context context))
        (when (tool-result-concludes-turn-p result) (setf concluded t))
        (incf committed))))
  (values committed concluded))

;;; ---------------------------------------------------------------------------
;;; One group
;;; ---------------------------------------------------------------------------

(defun %run-group (registry session turn step group mode signal accept-context pool
                   &optional max-parallel)
  "Run one exclusive barrier or one parallel group.

MODE is the group's own classification.  POOL supplies the workers a parallel
group's dispatch stage runs on, bounded by the pool's cap; NIL, an exclusive
group, and a cap of one all dispatch on this thread, one call at a time.

Answers `(:CONSUMED n :ABORTED p :CONCLUDED q)'.  CONSUMED is how many model-order
calls this group took — fewer than the group's length when a later call was
reclassified to exclusive, in which case the rest are the caller's next group.
ABORTED says every remaining call received a synthetic result; an internal failure
instead signals, leaving the started calls' `tool/call' rows and no results."
  (let* ((scheduler (tool-runtime-scheduler registry))
         (prepare (tool-scheduler-prepare scheduler))
         (dispatch (tool-scheduler-dispatch scheduler))
         (finalize (tool-scheduler-finalize scheduler))
         (finish (tool-scheduler-finish scheduler))
         (count (length group))
         (slots (make-array count :initial-element nil))
         ;; The stage each in-flight call was prepared into, kept so a settled
         ;; dispatch can be folded into the call it belongs to.
         (stages (make-array count :initial-element nil))
         (call-seqs (make-array count :initial-element nil))
         ;; The measured body duration of each dispatched call, written by the
         ;; body that ran it and read back when the result commits.
         (durations (make-array count :initial-element nil))
         ;; The cap is read once, when the group starts, which is what the
         ;; original's `runGroup' does; a channel exists only when the cap leaves
         ;; room for a second body to overlap the first.
         ;; A nested group (a subagent's tool batch, a PTC body) runs on a pool
         ;; worker already.  Submitting it back to the same pool can deadlock:
         ;; every worker is a parent body blocked on its child, and the child's
         ;; submissions never run.  Run the nested group inline instead.
         (reentrant *dispatch-worker*)
         (cap (if (and pool (eq mode :parallel) (not reentrant))
                  (max 1 (or max-parallel (funcall (%pool-limit pool))))
                  1))
         (channel (and pool (> cap 1) (not reentrant) (dispatch-pool-open pool)))
         ;; One lparallel category per group, so an early end kills only this
         ;; group's running bodies (B3).
         (category (and channel (gensym "DISPATCH-GROUP-")))
         (next-to-start 0)
         (in-flight 0)
         (started 0)
         (committed 0)
         (aborted (abort-signal-aborted-p signal))
         (failure nil)
         (concluded nil))
    (labels ((commit-ready ()
               (multiple-value-setq (committed concluded)
                 (%commit-settled session turn step group slots committed call-seqs
                                  durations finalize finish accept-context concluded)))
             (start-call (index)
               "Append INDEX's call row, prepare it, and start its dispatch."
               (let* ((call (nth index group))
                      ;; The `tool/call' row precedes every stage below, so a
                      ;; failure leaves the call recorded and no result fabricated.
                      (stage (progn
                               (setf (aref call-seqs index)
                                     (%append-tool-call session turn step (getf call :block)))
                               (incf started)
                               (%slot-stage (funcall prepare (getf call :exec)))))
                      ;; PREPARE mints the execution; its identity is what the
                      ;; registry's own tables are keyed on, so the dispatch stage
                      ;; and every later stage must be handed THIS one, never the
                      ;; pending call the planner built.
                      (exec (getf stage :exec)))
                 (cond
                   ((getf stage :needs-dispatch)
                    (setf (aref stages index) stage)
                    (if channel
                        (progn
                          (incf in-flight)
                          (dispatch-pool-submit pool channel index
                                                (lambda ()
                                                  (let ((started (get-internal-real-time)))
                                                    (unwind-protect
                                                         (funcall dispatch exec)
                                                      (setf (aref durations index)
                                                            (%body-elapsed-ms started)))))
                                                :category category))
                        ;; No pool, or no room in the cap: this thread is the lane.
                        (let ((started (get-internal-real-time)))
                          (setf (aref slots index)
                                (%slot-dispatched stage (funcall dispatch exec)))
                          (setf (aref durations index)
                                (%body-elapsed-ms started)))))
                   (t (setf (aref slots index) stage)))))
             (fill-pool ()
               "Start model-order calls while the cap allows and nothing forbids it."
               (loop while (and (not aborted)
                                (< next-to-start count)
                                (< in-flight cap))
                     do (when (and (plusp next-to-start)
                                   (eq mode :parallel)
                                   ;; Re-read later modes before start: a registry
                                   ;; change can turn a parallel call into an
                                   ;; exclusive barrier, which ends this group.
                                   (not (eq (getf (tool-runtime-execution-mode
                                                   registry (getf (nth next-to-start group)
                                                                  :exec))
                                                  :kind)
                                           :parallel)))
                          (return))
                        (start-call next-to-start)
                        (incf next-to-start)
                        (commit-ready)
                        ;; Abort may arrive while a pre-execute or a body runs.
                        (when (abort-signal-aborted-p signal)
                          (setf aborted t)
                          (return))))
             (settle-one ()
               "Fold one settled dispatch into its slot, and commit what that frees.

A receive that outlasts the pool's bound means a tool body never returned: dump
every thread's backtrace for the record, then record a structured failure so the
group — and the turn — ends with an error instead of blocking forever.  The
started calls keep their `tool/call' rows and no results, which is exactly what any
failure leaves, and the session stays replayable.  Answers T for a settled
dispatch, NIL for the timeout."
               (multiple-value-bind (report presentp)
                   (dispatch-pool-try-receive
                    channel (dispatch-pool-timeout-seconds pool))
                 (if (not presentp)
                     (progn
                       (dump-all-thread-backtraces)
                       ;; The group is over; do not leave its uncooperative
                       ;; bodies running on the pool (B3).
                       (when category
                         (dispatch-pool-cancel-group pool category))
                       (unless failure
                         (setf failure
                               (make-condition
                                'dispatch-timeout-error
                                :seconds (dispatch-pool-timeout-seconds pool)
                                :call-ids
                                (loop for index from 0 below count
                                      when (aref stages index)
                                        collect (getf (getf (nth index group)
                                                            :exec)
                                                      :call-id)))))
                       nil)
                     (let* ((index (car report))
                            (status (cadr report))
                            (value (cddr report)))
                       (decf in-flight)
                       (if (eq status :settled)
                           ;; Once a failure is recorded nothing further commits:
                           ;; the first failure is what the caller sees, and the
                           ;; started calls it leaves behind keep only their
                           ;; `tool/call' rows.
                           (unless failure
                             (setf (aref slots index)
                                   (%slot-dispatched (aref stages index) value))
                             (commit-ready))
                           (unless failure (setf failure value)))
                       t)))))
      (loop
        ;; A recorded failure ends the group: draining the rest would only wait on
        ;; a body that already proved it will not settle.
        (when failure (return))
        ;; The caller's abort can land while a body settles, and the original
        ;; re-reads the signal here -- before FILL-POOL -- so a cancelled group
        ;; starts no further dispatch.
        (when (abort-signal-aborted-p signal)
          (setf aborted t))
        (when (and (not aborted) (< next-to-start count)) (fill-pool))
        (when (or failure (zerop in-flight)) (return))
        (settle-one))
      (cond
        ;; Every started body has settled; now the first failure surfaces.
        (failure
         (when category (dispatch-pool-cancel-group pool category))
         (error failure))
        (aborted
         ;; Started calls committed above; every remaining model call then receives
         ;; an ordered synthetic result before the turn aborts.
         (loop for index from started below count
               do (%append-skipped-tool-call session turn step
                                             (getf (nth index group) :block)))
         (list :consumed count :aborted t :concluded concluded))
        (t
         (unless (= committed started)
           (error 'uncommitted-tool-calls-error))
         (list :consumed started :aborted nil :concluded concluded))))))

;;; ---------------------------------------------------------------------------
;;; One assistant step
;;; ---------------------------------------------------------------------------

(defun execute-tool-batch (ctx turn step tool-calls signal accept-context pool
                           &key tool-set max-parallel registry agents)
  "Schedule one assistant step's tool calls by their live concurrency mode.

CTX is the loop context the caller owns.  It is kept in the signature because the
executor seam already passes it and it is where a future composition key belongs,
but nothing here resolves a service through it: REGISTRY is the tool registry the
step executes against and AGENTS is the live agent registry whose initiator
becomes each call's `:agent`.  Both arrive as arguments because a native service
must not reach a sibling through the surrounding tree.

TOOL-CALLS are the assistant's calls in model order, SIGNAL is the step's abort
signal, ACCEPT-CONTEXT receives every committed result's context for the next step
boundary, and POOL is the workers a parallel group's dispatch stage runs on — NIL
runs every call on this thread.  Answers `(:CONCLUDED p)'.

Each group's live mode decides its own shape: a parallel-safe call takes the rest
of the plan with it unless a later call's own mode says otherwise, and an
exclusive call is a barrier of one.  Ordinary completion commits every started
call's result in order.  Abort drains them, records synthetic results for the calls
it never started, and returns with the signal still aborted.  An internal failure
signals, leaving the started calls' rows and no fabricated results."
  (declare (ignore ctx))
  (let* ((registry (or registry
                       (error "execute-tool-batch requires :REGISTRY, the tool registry to execute against")))
         (agents (or agents
                     (error "execute-tool-batch requires :AGENTS, the live agent registry")))
         (agent (eikonal.harness.native.agent:agent-registry-require-initiator agents))
         (session (eikonal.harness.native.agent:agent-session agent))
         (planned (map 'list
                       (lambda (block)
                         (list :block block
                               :exec (append
                                      (list :call-id (content-block-id block)
                                            :name (content-block-name block)
                                            :arguments (%parse-arguments
                                                        (content-block-arguments block))
                                            :agent agent
                                            :signal signal)
                                      (when tool-set (list :tool-set tool-set)))))
                       tool-calls))
         (count (length planned))
         (next 0)
         (concluded nil))
    (loop while (< next count)
          for first = (nth next planned)
          for mode = (getf (tool-runtime-execution-mode
                            registry (getf first :exec))
                           :kind)
          for group = (if (eq mode :parallel) (subseq planned next) (list first))
          for outcome = (%run-group registry session turn step group mode signal
                                    accept-context pool max-parallel)
          do (incf next (getf outcome :consumed))
             (when (getf outcome :concluded) (setf concluded t))
             (when (getf outcome :aborted)
               (dolist (call (nthcdr next planned))
                 (%append-skipped-tool-call session turn step (getf call :block)))
               (return (list :concluded concluded))))
    (list :concluded concluded)))
