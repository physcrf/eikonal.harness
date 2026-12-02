;;;; plugin.lisp --- the recovery plugin: its projection, its listener, and its wait
;;;;
;;;; Port of the plugin cases of `tests/retry.spec.ts'.  The original drives a
;;;; whole agent loop with a scripted LlmAdapter; this build has no scripted
;;;; adapter in this system, so the `agent/request-error' waterfall is driven with
;;;; the payload the loop hands it, over a real store-published session and the
;;;; real projection registry.  Two adaptations follow from that:
;;;;
;;;;   * the original's `records the scheduled delay before retrying the request',
;;;;     `retries an EMPTY_RESPONSE error finish under the default retryable codes',
;;;;     `applies bounded exponential jitter and stops after the configured
;;;;     budget', and `delegates non-transient failures without scheduling a timer'
;;;;     observe the decision, the durable records, and the projection state rather
;;;;     than a second provider call;
;;;;   * the fake timers the original cancels through are replaced by a real abort
;;;;     of the request's own signal during a real wait, and by the lifetime guard
;;;;     a callback captured before disposal meets.
;;;;
;;;; The subject throughout is the plugin, so the retryable-code and budget rules
;;;; themselves stay in `retry.lisp': every case below states a policy and reads
;;;; what the mounted plugin did with it.

(in-package #:eikonal.harness.native.llm-retry/tests)

(in-suite retry-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))


(defun mount-llm-retry (ctx &optional config)
  "Mount the native retry service over CTX, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-llm-retry-service
                :context ctx
                :registry (context-get ctx +session-projections-service-name+)
                :logger (cordis:context-logger ctx)
                :configuration config))
         :provide nil)))

(defun plugin-context ()
  "A context carrying the three services the plugin composes with."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    ctx))

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun retry-harness ()
  "Mount the plugin over a store-published session and a stub agent.

Answers (VALUES CTX FIBER AGENT SESSION).  The plugin mounts after the registries
and before the session, which is the order a driver mounts them in: the store
publishes `session/created' to the projection registry the plugin has already
registered its unit with."
  (let* ((ctx (plugin-context))
         (fiber (mount-llm-retry ctx))
         (session (session-store-create
                   (context-get ctx +sessions-service-name+)
                   ctx
                   (format nil "llm-retry-~d" (incf *session-counter*))))
         (agent (make-instance 'agent
                               :id (session-id session)
                               :session session
                               :inbox nil
                               :ctx ctx)))
    (values ctx fiber agent session)))

;;; ---------------------------------------------------------------------------
;;; Fixtures and readers
;;; ---------------------------------------------------------------------------

(defun empty-policy (&key (max-retries 2) (initial-delay-ms 1) (max-delay-ms 1))
  "A normal policy retrying only the empty-response code, with a tiny wait."
  (normal-policy :max-retries max-retries
                 :retryable-codes (vector +empty-response-code+)
                 :initial-delay-ms initial-delay-ms
                 :max-delay-ms max-delay-ms))

(defun empty-failure ()
  "The degenerate completion the deepseek adapter classifies as EMPTY_RESPONSE."
  (llm-failure :message "model returned a completed response with no content"
               :code +empty-response-code+))

(defun fail-request (ctx agent policy &key (provider "mock") (failure (empty-failure))
                                          (signal (make-abort-signal)))
  "Drive one failed attempt through the `agent/request-error' waterfall.

Answers the composed decision.  The innermost continuation answers
`(:kind :delegated)' and accepts the arguments EIKONAL.HARNESS.CORDIS's waterfall calls it
with, which is the shape EIKONAL.HARNESS.CORE.AGENT's own dispatcher wraps."
  (context-waterfall
   ctx 'agent/request-error
   (list :agent agent :turn 1 :step 1 :provider provider
         :failure failure :retry-policy policy :signal signal)
   (lambda (&rest ignored)
     (declare (ignore ignored))
     (list :kind :delegated))))

(defun retry-events (session)
  "SESSION's retry records, in log order, as (TYPE . DATA) conses."
  (loop for event across (session-events session 0 nil :decode nil)
        when (member (event-type event) (list +retry-event+ +retry-started-event+))
          collect (cons (event-type event) (event-data event))))

(defun retry-records (session)
  "The data of every `llm/retry' record SESSION logged, oldest first."
  (loop for (type . data) in (retry-events session)
        when (eq type +retry-event+) collect data))

(defun retry-started-records (session)
  "The data of every `llm/retry-started' record SESSION logged, oldest first."
  (loop for (type . data) in (retry-events session)
        when (eq type +retry-started-event+) collect data))

(defun retry-numbers (session)
  "The scheduled attempt number of every `llm/retry' record, oldest first."
  (mapcar (lambda (data) (getf data :retry)) (retry-records session)))

;;; ---------------------------------------------------------------------------
;;; The decision the listener reaches
;;; ---------------------------------------------------------------------------

(test retries-a-retryable-code-up-to-the-policy-budget
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let ((policy (empty-policy)))
      (is (equal (list :kind :retry) (fail-request ctx agent policy)))
      (is (equal (list :kind :retry) (fail-request ctx agent policy)))
      ;; The third failure is past the budget, so the downstream continuation
      ;; answers and no third wait is scheduled.
      (is (equal (list :kind :delegated) (fail-request ctx agent policy)))
      (is (equal '(1 2) (retry-numbers session)))
      (is (= 2 (length (retry-started-records session)))))))

(test delegates-a-failure-the-policy-does-not-retry
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (is (equal (list :kind :delegated)
               (fail-request ctx agent (empty-policy)
                             :failure (llm-failure :message "bad key" :code "AUTH"))))
    (is (null (retry-events session)))))

(test resets-the-budget-on-step-start
  ;; The retry budget is per step: a new step's `step/start' empties the projection
  ;; state, so the next failure of the same route counts from one again.
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let ((policy (empty-policy)))
      (fail-request ctx agent policy)
      (fail-request ctx agent policy)
      (is (equal (list :kind :delegated) (fail-request ctx agent policy)))
      (session-append session :step/start (list :turn 1 :step 2))
      (is (equal (list :kind :retry) (fail-request ctx agent policy)))
      (is (equal '(1 2 1) (retry-numbers session))))))

;;; ---------------------------------------------------------------------------
;;; What the projection keeps
;;; ---------------------------------------------------------------------------

(test tracks-one-chain-per-provider-and-policy
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let* ((policy (empty-policy))
           (registry (context-get ctx +session-projections-service-name+))
           (key (retry-state-key "mock" (retry-policy-key policy))))
      (fail-request ctx agent policy)
      (let* ((state (session-projection-registry-state-of
                     registry session +llm-retry-projection-key+))
             (entry (second (member key state :test #'equal))))
        (is (equal 1 (getf entry :retry)))
        (is (stringp (getf entry :retry-id))))
      ;; A second route with the same failure and the same policy counts from zero
      ;; in its own chain.
      (fail-request ctx agent policy :provider "other")
      (let* ((state (session-projection-registry-state-of
                     registry session +llm-retry-projection-key+))
             (other (second (member (retry-state-key "other" (retry-policy-key policy))
                                    state :test #'equal))))
        (is (equal 1 (getf other :retry)))
        (is (= 2 (length (retry-records session))))))))

;;; ---------------------------------------------------------------------------
;;; The durable records and the wait between them
;;; ---------------------------------------------------------------------------

(test records-the-scheduled-wait-before-it-and-the-attempt-that-follows
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let* ((policy (empty-policy :initial-delay-ms 40 :max-delay-ms 40))
           (start (get-internal-real-time))
           (decision (fail-request ctx agent policy)))
      (is (equal (list :kind :retry) decision))
      ;; The wait really happened between the two records, so the order below is
      ;; not merely the order two adjacent appends left.
      (is (>= (- (get-internal-real-time) start)
              (* 0.03 internal-time-units-per-second)))
      (is (equal (list +retry-event+ +retry-started-event+)
                 (mapcar #'car (retry-events session))))
      (let* ((scheduled (first (retry-records session)))
             (started (first (retry-started-records session))))
        (is (equal (list :retry-id (getf scheduled :retry-id)
                         :turn 1 :step 1 :provider "mock" :mode :normal
                         :policy-key (retry-policy-key policy)
                         :retry 1 :max-retries 2 :delay-ms 40
                         :failure (empty-failure))
                   scheduled))
        (is (equal (list :retry-id (getf scheduled :retry-id)
                         :turn 1 :step 1 :retry 1)
                   started))))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(test an-already-aborted-request-never-schedules-a-retry
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let ((signal (make-abort-signal)))
      (abort-signal-abort signal "cancelled")
      (is (null (fail-request ctx agent (empty-policy) :signal signal)))
      (is (null (retry-events session))))))

(test a-cancellation-during-the-wait-ends-it-without-a-retry-decision
  ;; The scheduled wait is durable before the wait; a cancellation that lands in
  ;; it answers NIL, so the attempt after it is never recorded and the turn keeps
  ;; its failure.
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (declare (ignore fiber))
    (let* ((policy (empty-policy :initial-delay-ms 5000 :max-delay-ms 5000))
           (signal (make-abort-signal))
           (result :unset)
           (thread (sb-thread:make-thread
                    (lambda ()
                      (setf result (fail-request ctx agent policy :signal signal))))))
      (sleep 0.05)
      (abort-signal-abort signal "cancelled")
      (sb-thread:join-thread thread)
      (is (null result))
      (is (equal (list +retry-event+) (mapcar #'car (retry-events session)))))))

(test a-callback-captured-before-disposal-does-not-recover
  ;; A waterfall may have captured this listener before its registration was
  ;; removed.  The lifetime abort must stop that stale callback from entering the
  ;; policy, which is the guard the original keeps for the same window.
  (multiple-value-bind (ctx fiber agent session) (retry-harness)
    (let ((captured nil))
      ;; Prepended, so the continuation it captures wraps the plugin's listener.
      (context-on ctx 'agent/request-error
                  (lambda (payload next)
                    (declare (ignore payload))
                    (setf captured next)
                    nil)
                  :prepend t)
      (fail-request ctx agent (empty-policy))
      (is (functionp captured))
      (fiber-dispose fiber)
      (is (null (funcall captured)))
      (is (null (retry-events session))))))

;;; ---------------------------------------------------------------------------
;;; The executor config
;;; ---------------------------------------------------------------------------

(test refuses-a-policy-stated-on-the-executor
  (let ((ctx (plugin-context)))
    (is (search "retryPolicy belongs under each provider configuration"
                (error-text
                 (lambda ()
                   (fiber-await
                    (mount-llm-retry ctx (list :retry-policy (list :mode :always))))))))))

(test refuses-an-unknown-executor-key
  (let ((ctx (plugin-context)))
    (is (search "unknown key"
                (error-text
                 (lambda ()
                   (fiber-await
                    (mount-llm-retry ctx (list :retry-polciy nil)))))))))
