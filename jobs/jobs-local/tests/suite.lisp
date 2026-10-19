;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the fixtures in `jobs/jobs-local/tests/jobs.spec.ts'.  A stub agent is
;;;; a real EIKONAL.HARNESS.CORE.AGENT:AGENT over a real session, registered in a real agent
;;;; registry, because owner cleanup is attached to the exact agent's scope.  A
;;;; controllable producer is a job-completion the case settles on demand, which is
;;;; the port's answer for a JS `Promise.withResolvers'.
;;;;
;;;; One fixture has no synchronous counterpart upstream and is stated this way
;;;; here: `tick()', which let the producer's settlement continuation (a `done.then')
;;;; run a microtask later.  A JOB-COMPLETION settles its listeners inside the
;;;; settling call, so a case observes the settled record immediately after it
;;;; settles the producer — no tick is needed and none is written.

(in-package #:eikonal.harness.jobs.jobs-local/tests)

(def-suite jobs-local-suite
  :description "The process-local job registry: admission, ids, ownership isolation, reads, settlement listeners, kill, wait, owner cleanup, and disposal.")

(in-suite jobs-local-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((config (if (and (eq plugin 'local-job-registry)
                         (not (member :id-mode config)))
                    ;; Fixtures name job ids up front; the id scheme is configurable.
                    (list* :id-mode "sequential" config)
                    config)))
    (let ((fiber (if config
                     (cordis:context-plugin ctx plugin config)
                     (cordis:context-plugin ctx plugin))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      fiber)))

(defun registry-of (ctx)
  "The jobs registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +jobs-service-name+))

;;; ---------------------------------------------------------------------------
;;; Stub agents
;;; ---------------------------------------------------------------------------

(defun stub-agent (ctx raw-id &optional preset-scope)
  "A live agent named RAW-ID whose context is a fresh owner scope.

PRESET-SCOPE, when stated, is a scope KEY the agent's own key is parented to,
reproducing what `agentPresets.compose' does: the registry's chain walk then
reaches that preset's layer.  Answers (VALUES AGENT FIBER)."
  (let* ((fiber (plug ctx (lambda (inner config)
                            (declare (ignore inner config))
                            nil)))
         (owner-ctx (if preset-scope
                        (eikonal.harness.core.scope:scope-ctx
                         (eikonal.harness.core.scope:create-scope (cordis:fiber-ctx fiber)
                                                      (gensym "AGENT-SCOPE-")
                                                      :parent preset-scope))
                        (cordis:fiber-ctx fiber)))
         (session (eikonal.harness.core.session:session-create raw-id))
         (agent (make-instance 'agent
                               :id raw-id
                               :session session
                               :ctx owner-ctx
                               :inbox nil)))
    (values agent fiber)))

(defun dispose-agent-scope (fiber)
  "Dispose the owner scope FIBER, as agent disposal does."
  (cordis:fiber-dispose fiber))

;;; ---------------------------------------------------------------------------
;;; Controllable producers
;;; ---------------------------------------------------------------------------

(defun producer (&key (kind "bash") (label "sleep 60") owner output-limit-bytes
                      read-output cancel (done nil))
  "A controllable producer start-spec.

Answers a plist `(:SPEC … :COMPLETION … :SETTLE FN :REJECT FN :CANCELS FN)'.
DONE, when supplied, is the completion the producer settles; otherwise a fresh one
is minted.  CANCEL, when supplied, runs after the reason is recorded — the hook a
case uses to settle the producer at cancellation."
  (let* ((completion (or done (make-job-completion)))
         (cancels '())
         (hooks (list :cancel (lambda (&optional reason)
                                (setf cancels (append cancels (list reason)))
                                (when cancel (funcall cancel reason)))
                      :done completion
                      :read-output read-output))
         (spec (append (list :kind kind :label label)
                       (when owner (list :owner owner))
                       (when output-limit-bytes
                         (list :output-limit-bytes output-limit-bytes))
                       (list :run (lambda () hooks)))))
    (list :spec spec
          :completion completion
          :settle (lambda (outcome) (job-completion-settle completion outcome))
          :reject (lambda (condition) (job-completion-fail completion condition))
          :cancels (lambda () cancels))))

(defun producer-settle (p outcome)
  "Settle producer P with OUTCOME, which records the job synchronously."
  (funcall (getf p :settle) outcome))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defun harness (&optional (config '()))
  "A context with the agent registry, the job registry, and a global controller."
  (let ((ctx (cordis:make-context)))
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry config)
    (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
    ctx))

(defun attach-controller-in (ctx)
  "Attach a controller the way `tool-jobs' does: from a plugin whose own inject
resolves `ctx.jobs', so the controller files into THAT context's scope layer.

Answers the plugin's fiber, which a case disposes to unload the contribution."
  (cordis:context-inject
   ctx (list +jobs-service-name+)
   (lambda (inner config)
     (declare (ignore config))
     (job-registry-attach-controller (registry-of inner) inner "tool-jobs"))))

(defun register-agent (ctx agent)
  "Register AGENT in CTX's agent registry, answering the detach disposer."
  (agent-registry-register (cordis:context-get ctx +agents-service-name+) ctx agent))

;;; ---------------------------------------------------------------------------
;;; In-flight waits
;;; ---------------------------------------------------------------------------
;;; A Common Lisp `wait' blocks, so a case that means a wait to be IN FLIGHT while
;;; something else settles or aborts must run the wait on a helper thread.  These
;;; two functions are that helper: RUN-ASYNC starts THUNK and answers a box, and
;;; AWAIT-ASYNC joins it and answers (VALUES RESULT CONDITION).

(defun run-async (thunk)
  "Run THUNK on a helper thread, answering a result box the caller joins."
  (let ((box (list :done nil :value nil :error nil)))
    (let ((thread (sb-thread:make-thread
                   (lambda ()
                     (handler-case
                         (setf (getf box :value) (funcall thunk))
                       (error (condition) (setf (getf box :error) condition)))
                     (setf (getf box :done) t)))))
      (values box thread))))

(defun await-async (box thread)
  "Join THREAD and answer the two values RUN-ASYNC's box holds."
  (sb-thread:join-thread thread)
  (values (getf box :value) (getf box :error)))

(defun poll-until (predicate &key (seconds 5))
  "Poll PREDICATE every five milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (when (funcall predicate) (return t))
      (when (> (get-internal-real-time) deadline) (return nil))
      (sleep 0.005))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'jobs-local-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness process-local job registry Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness process-local job registry test suite failed."))
    passed))