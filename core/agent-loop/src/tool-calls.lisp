;;;; tool-calls.lisp --- scheduling one assistant step's tool calls
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/tool-calls.ts).
;;;;
;;;; Exclusive calls form barriers; parallel calls run as one group and are
;;;; reclassified before they start.  Dispatch, policy, results, and result
;;;; context all stay in MODEL order.  Abort records synthetic error results for
;;;; the calls it skipped so replay stays valid, and a terminal failure preserves
;;;; the already-recorded `tool/call' events without fabricating results.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The pool is one lane
;;;;     The original starts parallel-safe calls into a bounded rolling pool and
;;;;     orders their commits through `Promise.race' and a head-of-line cursor.
;;;;     There is no event loop here: a dispatch is a synchronous call returning
;;;;     its outcome, so at most one call is ever in flight and every settled call
;;;;     commits before the next one starts.  What the lane bought is kept exactly
;;;;     — `tool/call' appended, prepare, dispatch, commit, all in model order —
;;;;     and so is the barrier rule: a later call reclassified to exclusive ends
;;;;     the group, leaving the rest for the caller's next group.
;;;;
;;;;   `maxParallelToolCalls' has no pool to bound
;;;;     The cap bounds in-flight dispatches; a lane holds one.  This file
;;;;     therefore does not read it.  The deployment cap is still resolved and
;;;;     validated at its own config boundary, which is the same treatment
;;;;     DSH.CORE.TOOLS gives `maxParallelSubCalls' now that its own scheduler is
;;;;     a lane.
;;;;
;;;;   The scheduler-failure bookkeeping is gone
;;;;     `schedulerFailure ??= …' plus `Promise.allSettled(inFlight.values())'
;;;;     exist to rethrow the FIRST failure after every concurrently started
;;;;     dispatch has settled.  With one lane there is nothing to drain, so the
;;;;     first failure simply propagates — with its `tool/call' row already
;;;;     committed and no result fabricated, which is the property the original
;;;;     preserves.
;;;;
;;;;   `parseArguments' is `json-parse'
;;;;     Invalid JSON is kept as the raw text and an empty input maps to the empty
;;;;     object, which is what the model's `{}' is here.
;;;;
;;;;   The aborted result names `"AbortError"' literally
;;;;     Upstream spells the name and the code as literals at that one site; the
;;;;     port keeps the name literal and takes the code from the registry's own
;;;;     export, so the two cannot drift.

(in-package #:dsh.core.agent-loop)

;;; ---------------------------------------------------------------------------
;;; Durable rows
;;; ---------------------------------------------------------------------------

(defun %append-tool-call (session turn step block)
  "Append a started call and answer the event seq its result must cite."
  (event-seq (session-append session :tool/call
                             (list :turn turn :step step
                                   :call-id (content-block-id block)
                                   :name (content-block-name block)
                                   :arguments (content-block-arguments block)))))

(defun %append-tool-result (session turn step block result call-seq)
  "Append a model-ordered result linked to its call event."
  (session-append session :tool/result
                  (append (list :turn turn :step step
                                :message (create-tool-result-message
                                          (content-block-id block)
                                          (getf result :content)
                                          (getf result :is-error)))
                          (when (getf (getf result :error) :info)
                            (list :error (getf (getf result :error) :info)))
                          ;; The tool's private presentation payload (e.g. a
                          ;; result-time diff), persisted so a UI bridge can
                          ;; reproduce the card on replay.
                          (when (getf result :meta)
                            (list :meta (getf result :meta))))
                  :surface-op :append
                  :source-event-seqs (vector call-seq)))

(defun %append-skipped-tool-call (session turn step block)
  "Append the durable call/result pair for a model call skipped after cancellation."
  (let ((call-seq (%append-tool-call session turn step block)))
    (%append-tool-result
     session turn step block
     (list :content (vector (list :type :text
                                  :text "Error: tool call aborted before dispatch"))
           :is-error t
           :error (list :message "tool call aborted before dispatch"
                        :info (list :name "AbortError"
                                    :code dsh.core.tools:+tool-aborted-before-dispatch+)))
     call-seq)))

;;; ---------------------------------------------------------------------------
;;; Arguments
;;; ---------------------------------------------------------------------------

(defun %parse-arguments (raw)
  "Parse model arguments, preserving invalid JSON as text and mapping empty input to `{}'."
  (if (and (stringp raw) (plusp (length raw)))
      (handler-case (dsh.util.json:json-parse raw)
        (error () raw))
      dsh.util.json:+empty-object+))

;;; ---------------------------------------------------------------------------
;;; The settled slot
;;; ---------------------------------------------------------------------------

(defun %slot-for (prepared dispatch)
  "The settled slot one PREPARE answer and the following DISPATCH stage produce.

`:NEEDS-POST' records whether the result still owes the post-execute stage, which
is the original's `outcome.kind === 'post-result'`."
  (let ((kind (getf prepared :kind)))
    (cond
      ((eq kind :dispatch)
       (let ((outcome (funcall dispatch (getf prepared :exec))))
         (list :exec (getf prepared :exec)
               :result (getf outcome :result)
               :needs-post (eq (getf outcome :kind) :post-result))))
      ((eq kind :post-result)
       (list :exec (getf prepared :exec)
             :result (getf prepared :result)
             :needs-post t))
      ((eq kind :final-result)
       (list :exec (getf prepared :exec)
             :result (getf prepared :result)
             :needs-post nil))
      (t (dsh.util.values:assert-never kind "tool-call scheduler prepare result")))))

(defun %commit-settled (session turn step group slots committed call-seqs
                        finalize finish accept-context concluded)
  "Commit every settled call from COMMITTED onward, in model order.

Answers the new committed count and whether any committed result concluded the
turn.  COMMITTED advances only across contiguous slots, so an unsettled earlier
call holds every later result back — the head-of-line rule the original's pool
needs and this lane keeps."
  (loop
    (when (>= committed (length group)) (return))
    (let ((slot (aref slots committed)))
      (unless slot (return))
      (let* ((call (nth committed group))
             (result (if (getf slot :needs-post)
                         (funcall finalize (getf slot :exec) (getf slot :result))
                         (funcall finish (getf slot :exec) (getf slot :result)))))
        (%append-tool-result session turn step (getf call :block) result
                             (aref call-seqs committed))
        ;; A result with no contexts is the common case; `GETF' already answers
        ;; NIL for it, so there is no empty list to coerce from.
        (dolist (context (coerce (getf result :additional-contexts) 'list))
          (funcall accept-context context))
        (when (eq t (getf result :concludes-turn)) (setf concluded t))
        (incf committed))))
  (values committed concluded))

;;; ---------------------------------------------------------------------------
;;; One group
;;; ---------------------------------------------------------------------------

(defun %run-group (registry session turn step group mode signal accept-context)
  "Run one exclusive barrier or one parallel group.

Answers `(:CONSUMED n :ABORTED p :CONCLUDED q)'.  CONSUMED is how many model-order
calls this group took — fewer than the group's length when a later call was
reclassified to exclusive, in which case the rest are the caller's next group.
ABORTED says every remaining call received a synthetic result; an internal failure
instead signals, leaving the started calls' `tool/call' rows and no results."
  (let* ((scheduler (dsh.core.tools:tool-runtime-scheduler registry))
         (prepare (getf scheduler :prepare))
         (dispatch (getf scheduler :dispatch))
         (finalize (getf scheduler :finalize))
         (finish (getf scheduler :finish))
         (count (length group))
         (slots (make-array count :initial-element nil))
         (call-seqs (make-array count :initial-element nil))
         (started 0)
         (committed 0)
         (aborted (dsh.util.timeout:abort-signal-aborted-p signal))
         (concluded nil))
    (loop for index from 0 below count
          while (not aborted)
          do (progn
               ;; Re-read later modes before start: a registry change can turn a
               ;; parallel call into an exclusive barrier, which ends this group.
               (when (and (plusp index)
                          (eq mode :parallel)
                          (not (eq (getf (dsh.core.tools:tool-runtime-execution-mode
                                          registry (getf (nth index group) :exec))
                                         :kind)
                                   :parallel)))
                 (return))
               ;; The `tool/call' row precedes every stage below, so a failure
               ;; leaves the call recorded and no result fabricated.
               (let* ((call (nth index group))
                      (prepared (progn
                                  (setf (aref call-seqs index)
                                        (%append-tool-call session turn step (getf call :block)))
                                  (incf started)
                                  (funcall prepare (getf call :exec)))))
                 (setf (aref slots index) (%slot-for prepared dispatch)))
               (multiple-value-setq (committed concluded)
                 (%commit-settled session turn step group slots committed call-seqs
                                  finalize finish accept-context concluded))
               ;; Abort may arrive while a pre-execute or the dispatch itself runs.
               (when (dsh.util.timeout:abort-signal-aborted-p signal)
                 (setf aborted t))))
    (if aborted
        ;; Started calls committed above; every remaining model call then receives
        ;; an ordered synthetic result before the turn aborts.
        (progn
          (loop for index from started below count
                do (%append-skipped-tool-call session turn step
                                              (getf (nth index group) :block)))
          (list :consumed count :aborted t :concluded concluded))
        (progn
          (unless (= committed started)
            (error "tool-call scheduler: uncommitted settled calls"))
          (list :consumed started :aborted nil :concluded concluded)))))

;;; ---------------------------------------------------------------------------
;;; One assistant step
;;; ---------------------------------------------------------------------------

(defun execute-tool-calls (ctx turn step tool-calls signal accept-context)
  "Schedule one assistant step's tool calls by their live concurrency mode.

CTX is the loop context that reaches the tool registry and carries the initiating
Agent that becomes each call's `:agent'.  TOOL-CALLS are the assistant's calls in
model order, SIGNAL is the step's abort signal, and ACCEPT-CONTEXT receives every
committed result's context for the next step boundary.  Answers `(:CONCLUDED p)'.

Ordinary completion commits every started call's result in order.  Abort drains
them, records synthetic results for the calls it never started, and returns with
the signal still aborted.  An internal failure signals, leaving the started calls'
rows and no fabricated results."
  (let* ((agents (cordis:context-get ctx dsh.core.agent:+agents-service-name+))
         (agent (dsh.core.agent:agent-registry-require-initiator agents))
         (session (dsh.core.agent:agent-session agent))
         (registry (cordis:context-get ctx dsh.core.tools:+tool-runtime-service-name+))
         (planned (map 'list
                       (lambda (block)
                         (list :block block
                               :exec (list :call-id (content-block-id block)
                                           :name (content-block-name block)
                                           :arguments (%parse-arguments
                                                       (content-block-arguments block))
                                           :agent agent
                                           :signal signal)))
                       tool-calls))
         (count (length planned))
         (next 0)
         (concluded nil))
    (loop while (< next count)
          for first = (nth next planned)
          for mode = (getf (dsh.core.tools:tool-runtime-execution-mode
                            registry (getf first :exec))
                           :kind)
          for group = (if (eq mode :parallel) (subseq planned next) (list first))
          for outcome = (%run-group registry session turn step group mode signal accept-context)
          do (incf next (getf outcome :consumed))
             (when (getf outcome :concluded) (setf concluded t))
             (when (getf outcome :aborted)
               (dolist (call (nthcdr next planned))
                 (%append-skipped-tool-call session turn step (getf call :block)))
               (return (list :concluded concluded))))
    (list :concluded concluded)))