;;;; coverage-edges.lisp --- the corners a coverage run reaches only by an odd path
;;;;
;;;; Port of `coverage-edges.spec.ts' (upstream 532 lines, 19 cases).  The subject
;;;; is the set of edges a coverage report points at because nothing ordinary
;;;; touches them: tool arguments that are not JSON, an empty argument string, a
;;;; throw that is not an Error, a disposal that lands mid-stream, an unrenderable
;;;; cause chain, a step or a turn close the log refuses, and the two bookkeeping
;;;; corners of the driver — a turn invoked without a reservation, and a next step
;;;; rejected after its turn has already stopped.
;;;;
;;;; Differences from the original, all of them consequences of two design
;;;; divergences: this port's driver runs to convergence inside the call that woke
;;;; it, and its event bus is a Common Lisp call rather than a JavaScript one.
;;;;
;;;;   The `internal/dispatch' veto is a listener on a session event's own dispatch
;;;;     Upstream arms `ctx.on('internal/dispatch', …)' to watch every dispatch and
;;;;     throws from it to refuse a durable append before it is committed.  The port
;;;;     has the same seam: `session-append' resolves its `session/event' listeners
;;;;     BEFORE it pushes the event, so `REFUSE-SESSION-EVENTS' is one listener on
;;;;     the root context's `internal/dispatch' that throws for one event type.  The
;;;;     throw escapes before the push, which is what makes a refused append leave
;;;;     no row behind.
;;;;
;;;;   `waitForIdle', `hang', and a resolvers gate have no counterpart
;;;;     `FOLLOWUP' drives its turn to the end before it answers, so every await is
;;;;     already satisfied, and a cancellation or a disposal the original delivers
;;;;     from a case body's timer is delivered here from inside a listener or a
;;;;     scripted model entry.
;;;;
;;;;   A non-condition throw is a SIMPLE-ERROR
;;;;     Common Lisp cannot throw a string or a plain object; `(error "~a" value)'
;;;;     signals a SIMPLE-ERROR whose report is that value's PRINC-TO-STRING.  The
;;;;     assertions therefore compare rendered text — `"(:CODE 500)"' where the
;;;;     original compares `'[object Object]''.
;;;;
;;;;   The tool layer's failure identity names the condition class
;;;;     The tools layer spells the original's `Error.name' as the condition class's
;;;;     downcased name, so a thrown `HARNESS.ERROR' arrives as `"harness.error"'
;;;;     where the original's is `'HarnessError''.
;;;;
;;;;   A closed step is closed once
;;;;     The original's catch attempts a second `step/end' append after its own
;;;;     close failed.  The port closes a step only in the `UNWIND-PROTECT' cleanup,
;;;;     so the second attempt — and the guard that skips it — has nothing to guard.
;;;;
;;;;   An LLM-ERROR is never rendered through its chain
;;;;     Upstream's settle renders the failure with `errorChain' and falls back to
;;;;     the adapter facts when that rendering collapses.  The port takes an
;;;;     LLM-ERROR's facts directly, so the sentinel cannot reach the log; the case
;;;;     keeps both halves, that the chain does collapse and that the log is free of
;;;;     it.
;;;;
;;;;   A disposal is delivered from the scripted model entry
;;;;     The original streams `'hang'' and disposes from a timer while the call
;;;;     waits.  The scripted entry here disposes the agent's own handle in flight,
;;;;     which is the same instant: the abort lands before the driver consumes a
;;;;     chunk, because the driver re-checks the signal between the call and the
;;;;     stream.
;;;;
;;;;   A queued turn can be queued without waking
;;;;     The case that refuses `turn/start' queues two prompts and drives neither
;;;;     from the case body.  Upstream's two `followup' calls both wake a driver
;;;;     whose first run then fails; here the first prompt is queued through
;;;;     `AGENT-SEND' with no wake, so exactly one driver run fails and both prompts
;;;;     stay pending.
;;;;
;;;;   A creation announces through the plugin, not through `harness()'
;;;;     Upstream's `harness' mounts the loop as a plugin.  The port's `PLUGIN-CTX'
;;;;     and `PLUGIN-AGENT' mount the same seven deployments and create through the
;;;;     same factory.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures this file owns
;;; ---------------------------------------------------------------------------

(define-condition hostile-error (error) ()
  (:documentation
   "A condition whose printing throws, which is the only way this port can make a
rendering collapse: JavaScript's hostile accessor has no counterpart, so the
hostile half has to be the condition itself."))

(defmethod print-object ((condition hostile-error) stream)
  (declare (ignore condition stream))
  (error "hostile accessor"))

(defun refuse-session-events (ctx type &key (message "vetoed session event") (times 1))
  "Refuse the next TIMES appends of the session event TYPE through CTX.

The original's `ctx.on('internal/dispatch', …)' armed to throw for one event type.
The listener watches the dispatch of `session/event' — the event bus publishes
every dispatch of a non-internal event as `internal/dispatch' before resolving its
callbacks — and throws when the dispatched event is of TYPE, which escapes before
the event reaches the log.  TIMES nil refuses every such append."
  (let ((remaining times))
    (context-on ctx 'internal/dispatch
                (lambda (mode name args this-ctx)
                  (declare (ignore mode this-ctx))
                  (when (and (string= "SESSION/EVENT" (string name))
                             (or (null remaining) (plusp remaining))
                             (eq type (event-type (second args))))
                    (when remaining (decf remaining))
                    (error "~a" message))))
    nil))

(defun collect-agent-errors (ctx)
  "Answer a thunk answering the errors CTX's `agent/error' notifications carried.

Upstream's case collects every report without narrowing it to one agent, and every
case here drives exactly one."
  (let ((errors '()))
    (context-on ctx :agent/error
                (lambda (payload) (push (getf payload :error) errors)))
    (lambda () (reverse errors))))

(defun collect-statuses (ctx)
  "Answer a thunk answering the statuses CTX's `agent/status' notifications carried."
  (let ((statuses '()))
    (context-on ctx :agent/status
                (lambda (payload) (push (getf payload :status) statuses)))
    (lambda () (reverse statuses))))

(defun first-call-arguments (session)
  "The raw arguments string SESSION's first `tool/call' recorded, or NIL."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :tool/call)
          return (getf (event-data event) :arguments)))

(defun result-meta (session call-id)
  "CALL-ID's persisted presentation metadata, or NIL."
  (let ((event (session-result session call-id)))
    (and event (getf (event-data event) :meta))))

;;; ---------------------------------------------------------------------------
;;; tool JSON parse
;;; ---------------------------------------------------------------------------

(test passes-through-non-json-arguments-without-crashing
  ;; The model emits a call whose arguments are not JSON.  The call row keeps the
  ;; raw text, and the loop still produces a result rather than dying.
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (vector (list :type :block-start
                                                             :index 0
                                                             :block-type :tool-call)
                                                       (list :type :block-end
                                                             :index 0
                                                             :block (list :type :tool-call
                                                                          :id "c1"
                                                                          :name "echo"
                                                                          :arguments "not json"))
                                                       (list :type :finish
                                                             :reason (list :kind :tool-calls)))
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "echo"
             :description "echo tool"
             :parameters (list "input" (list "type" "string"))
             ;; The original's body formats either a string or an object.  Here the
             ;; fixture validates the arguments first, so the raw text is refused
             ;; before this runs and the result is the tool layer's own refusal.
             :execute (lambda (args exec)
                        (declare (ignore exec))
                        (vector (list :type :text
                                      :text (if (stringp args)
                                                (format nil "raw: ~a" args)
                                                (format nil "~a" args))))))))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "use tool"))
      (is (equal "not json" (first-call-arguments session)))
      (is (not (null (session-result session "c1")))))))

(test uses-an-empty-object-for-empty-arguments
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (vector (list :type :block-start
                                                             :index 0
                                                             :block-type :tool-call)
                                                       (list :type :block-end
                                                             :index 0
                                                             :block (list :type :tool-call
                                                                          :id "c1"
                                                                          :name "noarg"
                                                                          :arguments ""))
                                                       (list :type :finish
                                                             :reason (list :kind :tool-calls)))
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "noarg"
             :description "no-arg tool"
             :parameters +empty-object+
             :execute (lambda (args exec)
                        (declare (ignore args exec))
                        (vector (list :type :text :text "ran with empty args"))))))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "use tool"))
      (is (not (null (session-result session "c1"))))
      (is (not (result-error-p session "c1")))
      (is (equal "ran with empty args" (result-text session "c1"))))))

;;; ---------------------------------------------------------------------------
;;; thrown-value propagation
;;; ---------------------------------------------------------------------------

(test preserves-a-non-condition-throw-from-pre-commit-validation
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (errors nil))
    ;; `turn/start' is refused, so neither prompt can open a turn.  The first is
    ;; queued without waking, so the single driver run the second one wakes is the
    ;; only one that meets the refusal.
    (refuse-session-events ctx :turn/start :message "naked string error")
    (setf errors (collect-agent-errors ctx))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-send agent (user-text "fails before turn start") :next-turn nil)
      (agent-followup agent (user-text "survives as the next item"))
      (is (= 1 (length (funcall errors))))
      ;; A string is not a condition here, so it arrives as a SIMPLE-ERROR whose
      ;; report is the string.
      (is (equal "naked string error" (princ-to-string (first (funcall errors)))))
      (is (zerop (length (mock-adapter-requests adapter))))
      (is (zerop (count :turn/start (event-types session))))
      (is (zerop (count :turn/end (event-types session))))
      (is (zerop (count :user/message (event-types session))))
      (is (= 2 (length (inbox-next-turn (agent-inbox agent))))))))

(test preserves-a-non-condition-throw-from-the-request-waterfall
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "irrelevant"))))
         (ctx (plugin-ctx))
         (threw nil))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (declare (ignore payload))
                  (if threw
                      (funcall next)
                      (progn (setf threw t)
                             ;; A plain object is not a condition either; the port
                             ;; renders it, which is what `[object Object]' is the
                             ;; original's rendering of.
                             (error "~a" (list :code 500))))))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (reason nil))
      (agent-followup agent (user-text "go"))
      (setf reason (car (last (turn-end-reasons (agent-session agent)))))
      (is (eq :error (getf reason :kind)))
      (is (equal (princ-to-string (list :code 500))
                 (getf (getf reason :error) :message))))))

;;; ---------------------------------------------------------------------------
;;; durable error rendering
;;; ---------------------------------------------------------------------------

(test renders-a-coded-error-thrown-from-a-plugin
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "turn 1"))))
         (ctx (plugin-ctx)))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (declare (ignore payload next))
                  ;; A plugin throwing an adapter-shaped error keeps its facts: the
                  ;; snapshot carries exactly what the constructor was given.
                  (error (make-llm-error "server overloaded" "RATE_LIMIT"))))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (reason nil))
      (agent-followup agent (user-text "go"))
      (setf reason (car (last (turn-end-reasons (agent-session agent)))))
      (is (not (null reason)))
      (is (same (list :kind :error
                      :error (list :message "server overloaded" :code "RATE_LIMIT"))
                reason)))))

;;; ---------------------------------------------------------------------------
;;; disposed vs aborted branching
;;; ---------------------------------------------------------------------------

(test classifies-a-disposal-during-streaming-as-disposed
  ;; The disposal wins the classification because the error path checks the abort
  ;; state before it reads anything else.
  (let* ((handle nil)
         (adapter (make-instance 'mock-adapter
                                 :script (list (acting-call
                                                (lambda () (dispose-handle handle))))))
         (ctx (lifecycle-harness adapter)))
    (setf handle (lifecycle-create ctx "dispose-mid-stream"))
    (let ((agent (agent-of handle)))
      (agent-followup agent (user-text "go"))
      (is (member (list :kind :aborted :reason (list :kind :disposed))
                  (turn-end-reasons (agent-session agent))
                  :test #'same)))))

;;; ---------------------------------------------------------------------------
;;; structured tool error propagation
;;; ---------------------------------------------------------------------------

(test forwards-a-tool-harness-error-onto-the-result
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "boom" +empty-object+)
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "boom"
             :description "always fails"
             :parameters +empty-object+
             :execute (lambda (args exec)
                        (declare (ignore args exec))
                        (error (make-condition 'eikonal.harness.native.llm:harness.error
                                               :message "exploded" :code "BOOM"))))))
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "go"))
      (is (result-error-p session "c1"))
      ;; The durable identity is the failure's name and code, and the name is this
      ;; port's condition class rather than the original's constructor name.
      (is (same (list :name "harness.error" :code "BOOM")
                (result-error session "c1"))))))

;;; ---------------------------------------------------------------------------
;;; request-error action edges
;;; ---------------------------------------------------------------------------

(test ignores-a-retry-action-returned-after-an-abort
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "busy" "RATE_LIMIT")
                                               (text-response "never used"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "retry-after-cancel" adapter)))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore next))
                  (agent-cancel (getf payload :agent) (list :kind :user))
                  (list :kind :retry)))
    (agent-followup agent (user-text "go"))
    ;; One failed request, no retry turn.
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (= 1 (count :turn/end (event-types (agent-session agent)))))))

(test does-not-retry-when-cancellation-raced-the-waterfall
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "busy" "RATE_LIMIT"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "retry-raced" adapter)))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  ;; The listener completes the chain first, then cancels, and only
                  ;; then answers: the driver's own re-check is what drops the
                  ;; answer, because the cancellation is already visible.
                  (let ((decision (funcall next)))
                    (declare (ignore decision))
                    (agent-cancel (getf payload :agent) (list :kind :user))
                    (is (eikonal.harness.util.timeout:abort-signal-aborted-p (getf payload :signal)))
                    (list :kind :retry))))
    (agent-followup agent (user-text "go"))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (eq :aborted
            (getf (car (last (turn-end-reasons (agent-session agent)))) :kind)))))

;;; ---------------------------------------------------------------------------
;;; stream failure edges
;;; ---------------------------------------------------------------------------

(test rethrows-a-mid-stream-throw-with-no-adapter-facts
  ;; A refused durable settlement is not an adapter-boundary failure, so it is not
  ;; offered to request recovery; the turn fails through the settle path instead.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "will be vetoed"))))
         (ctx (plugin-ctx))
         (recoveries 0))
    (refuse-session-events ctx :assistant/message :message "reject the first chunk")
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore payload next))
                  (incf recoveries)
                  nil))
    (let ((agent (plugin-agent ctx "stream-no-facts" adapter)))
      (agent-followup agent (user-text "go"))
      (is (zerop recoveries))
      (let ((reason (car (last (turn-end-reasons (agent-session agent))))))
        (is (eq :error (getf reason :kind)))))))

;;; ---------------------------------------------------------------------------
;;; post-turn continuation edges
;;; ---------------------------------------------------------------------------

(test answers-idle-for-a-waiter-whose-run-failed
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "unused"))))
         (ctx (plugin-ctx)))
    (refuse-session-events ctx :turn/start :message "veto turn start while a waiter is pending")
    (let ((agent (plugin-agent ctx "whenidle-refused" adapter)))
      (agent-followup agent (user-text "go"))
      ;; The failed run still converges: a waiter is answered, not left hanging.
      (is (agent-when-idle agent))
      (is (eq :idle (agent-status agent))))))

;;; ---------------------------------------------------------------------------
;;; persistent step-close rejection
;;; ---------------------------------------------------------------------------

(test publishes-the-terminal-status-when-step-close-is-refused
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "will not close"))))
         (ctx (plugin-ctx))
         (statuses nil))
    (refuse-session-events ctx :step/end :message "step close permanently rejected" :times nil)
    (setf statuses (collect-statuses ctx))
    (let ((agent (plugin-agent ctx "stepend-refused" adapter)))
      (agent-followup agent (user-text "go"))
      ;; The contained failure must not strand the status at running.
      (is (eq :idle (agent-status agent)))
      (is (same '(:running :idle) (funcall statuses)))
      (is (null (member :step/end (event-types (agent-session agent))))))))

;;; ---------------------------------------------------------------------------
;;; tool result meta persistence
;;; ---------------------------------------------------------------------------

(test records-presentation-meta-on-the-tool-result
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "meta-tool" +empty-object+)
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (tool-runtime-register
     (tools-of ctx) ctx
     (eikonal.harness.native.tools:define-tool
      (list :name "meta-tool"
            :description "carries presentation meta"
            :parameters +empty-object+
            :output (list :schema (list "type" "string")
                          :render (lambda (args value)
                                    (declare (ignore args))
                                    (vector (list :type :text :text value)))
                          :presentation-meta (lambda (args value)
                                               (declare (ignore args value))
                                               (list :presentation "diff-card")))
            :execute (lambda (args exec)
                       (declare (ignore args exec))
                       "ran"))))
    (let* ((agent (plugin-agent ctx "tool-meta" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "go"))
      (is (same (list :presentation "diff-card") (result-meta session "c1"))))))

;;; ---------------------------------------------------------------------------
;;; turn close failure containment
;;; ---------------------------------------------------------------------------

(test contains-a-refused-turn-end-append
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (errors nil))
    (refuse-session-events ctx :turn/end :message "reject turn end")
    (setf errors (collect-agent-errors ctx))
    (let ((agent (plugin-agent ctx "turnend-refused" adapter)))
      (agent-followup agent (user-text "go"))
      ;; The close failure is reported live; the machine still reaches idle and the
      ;; turn is not retried.
      (is (some (lambda (error) (contains "reject turn end" (princ-to-string error)))
                (funcall errors)))
      (is (eq :idle (agent-status agent)))
      (is (= 1 (length (mock-adapter-requests adapter)))))))

;;; ---------------------------------------------------------------------------
;;; recovery without a retry action
;;; ---------------------------------------------------------------------------

(test leaves-a-failed-turn-terminal-without-a-retry-action
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "down" "SERVICE_UNAVAILABLE"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "recovery-no-retry" adapter))
         (recoveries 0))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore payload next))
                  (incf recoveries)
                  nil))
    (agent-followup agent (user-text "go"))
    (is (= 1 recoveries))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (eq :error
            (getf (car (last (turn-end-reasons (agent-session agent)))) :kind)))))

;;; ---------------------------------------------------------------------------
;;; unrenderable failure settlement
;;; ---------------------------------------------------------------------------

(test keeps-the-failure-facts-when-the-chain-cannot-be-rendered
  (let* ((hostile (make-instance 'hostile-error))
         (thrown (make-llm-error "will become hostile" "SERVER" :cause hostile))
         (adapter (make-instance 'mock-adapter
                                 :script (list (lambda (options)
                                                 (declare (ignore options))
                                                 (error thrown)))))
         (ctx (plugin-ctx)))
    ;; The chain does collapse at the hostile node...
    (is (contains "<unrenderable value>" (error-chain thrown)))
    (let* ((agent (plugin-agent ctx "unrenderable" adapter))
           (reason nil))
      (agent-followup agent (user-text "go"))
      (setf reason (car (last (turn-end-reasons (agent-session agent)))))
      (is (eq :error (getf reason :kind)))
      ;; ...but the durable failure keeps the adapter facts, never the sentinel.
      (is (equal "will become hostile" (getf (getf reason :error) :message)))
      (is (not (contains "<unrenderable value>" (getf (getf reason :error) :message)))))))

;;; ---------------------------------------------------------------------------
;;; driver bookkeeping edges
;;; ---------------------------------------------------------------------------

(test refuses-a-direct-turn-without-a-driver-reservation
  (let* ((adapter (make-instance 'mock-adapter :script '()))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "turn-without-reservation" adapter)))
    (is (signalled-with "turn without driver reservation"
                        (lambda () (eikonal.harness.native.agent-loop::%turn agent))))
    (is (eq :idle (agent-status agent)))))

(test closes-a-turn-as-blocked-when-its-next-step-is-rejected
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "first step"))))
         (ctx (plugin-ctx))
         (proposals 0))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore payload))
                  (incf proposals)
                  (if (= proposals 2) (list :kind :reject) (funcall next))))
    (context-on ctx :agent/turn-stopping
                (lambda (payload)
                  (agent-inject (getf payload :agent)
                                (user-text "do not enter the next step" :plugin "test"))))
    (let* ((agent (plugin-agent ctx "reject-next-step" adapter))
           (reason nil))
      (agent-followup agent (user-text "go"))
      (is (= 2 proposals))
      (is (= 1 (length (mock-adapter-requests adapter))))
      (setf reason (car (last (turn-end-reasons (agent-session agent)))))
      (is (same (list :kind :blocked) reason)))))

(test keeps-the-step-boundary-balanced-when-a-failure-concludes-recovery
  ;; The failure finish-chunk path returns after `step/end' has already been
  ;; appended, so the boundary must not be closed a second time.
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (vector (list :type :usage
                                                             :usage (list :input-tokens 1
                                                                          :output-tokens 0))
                                                       (list :type :finish
                                                             :reason (list :kind :error
                                                                           :failure (list :message "empty"
                                                                                          :code "EMPTY_RESPONSE")))))))
         (ctx (plugin-ctx)))
    (let ((agent (plugin-agent ctx "finish-after-close" adapter)))
      (agent-followup agent (user-text "go"))
      (let ((session (agent-session agent)))
        (is (= 1 (count :step/end (event-types session))))
        (is (eq :error
                (getf (car (last (turn-end-reasons session))) :kind)))))))

;;; ---------------------------------------------------------------------------
;;; The turn/end error projection
;;; ---------------------------------------------------------------------------

(test turn-end-keeps-a-harness-errors-code
  "A HARNESS.ERROR that is neither an LLM failure nor an activation refusal still
carries its stable code into turn/end; flattening it to UNKNOWN erased the one
fact a durable reader routes on."
  (let ((projection
          (eikonal.harness.native.agent-loop::%turn-error
           (make-condition 'eikonal.harness.native.llm:harness.error
                           :code "FS_EIO" :message "disk went away"))))
    (is (equal "FS_EIO" (getf projection :code)))
    (is (search "disk went away" (getf projection :message))))
  (let ((projection
          (eikonal.harness.native.agent-loop::%turn-error
           (make-condition 'simple-error
                           :format-control "plain failure"
                           :format-arguments '()))))
    (is (equal "UNKNOWN" (getf projection :code)))
    (is (search "plain failure" (getf projection :message)))))
