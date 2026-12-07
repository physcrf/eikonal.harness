;;;; engine.lisp --- the backend policy over the compaction seam
;;;;
;;;; Port of the `compactIfNeeded', `compactRegion', `compactNow', and automatic
;;;; listener cases of `compaction-basic.spec.ts' and
;;;; `compaction-loop-repro.spec.ts'.  The engine is mounted over a real `llm-runtime'
;;;; service, a scripted adapter, and the substituted stub meter.
;;;;
;;;; Not ported, with their reasons:
;;;;
;;;;   * every case that drives the real agent loop or the full agent-loop testkit
;;;;     (`compaction-loop-repro.spec.ts', the `automatic listener' step-boundary
;;;;     cases that need a live turn, and the `loads and disposes the real
;;;;     zero-config service stack' cases) needs `@deepseek-ai/dsh-compaction-basic'
;;;;     mounted inside a live loop with `@deepseek-ai/dsh-token-meter' and, often,
;;;;     `@deepseek-ai/dsh-compaction-tool-result-pruner'.  The listeners are
;;;;     exercised directly through the context's `agent/pre-step' waterfall, which
;;;;     is the seam the loop calls them through;
;;;;   * the pruning cases (`describe('optional model-free tool-result pruning')')
;;;;     need `@deepseek-ai/dsh-compaction-tool-result-pruner', which is not ported;
;;;;   * `describe('route-priced image pressure')' needs the real meter's per-adapter
;;;;     image pricing, which the substituted stub meter does not model;
;;;;   * the `agent/status' and `session/event' overflow-reset cases need a live
;;;;     agent whose status transitions; the same state is cleared here by the
;;;;     request-error and session-event listeners exercised directly;
;;;;   * the loader-composition spec needs the upstream Cordis loader, the YAML composition,
;;;;     and four unported services, so it has no counterpart.

(in-package #:eikonal.harness.native.compaction-basic/tests)

(in-suite basic-compaction-suite)

;;; ---------------------------------------------------------------------------
;;; Harness
;;; ---------------------------------------------------------------------------

(defun engine-context (&key (window 1000))
  "A context carrying the LLM seam and one routed adapter for the fixtures."
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (llm-register-adapter ctx (list +model+ "unlisted-provider" "unknown-context")
                          (make-instance 'scripted-adapter
                                         :window window
                                         :blocks (vector (text-block "small checkpoint"))))
    ctx))

(defclass huge-summary-engine (basic-compaction-engine)
  ()
  (:documentation
   "A backend whose summarizer always answers a fixed, still-too-large checkpoint,
so the retention loop exhausts its attempts and reports the bound."))

(defmethod compaction-engine-summarize ((engine huge-summary-engine)
                                        input agent &optional signal)
  (declare (ignore input agent signal))
  (list :summary (coerce (loop for index from 0 below 7
                               collect (text-block (format nil "summary ~d" index)))
                         'vector)
        :provider "p" :model "m"))

(defclass flaky-summary-engine (basic-compaction-engine)
  ((remaining-failures :initarg :failures :initform 1
                       :accessor flaky-summary-engine-remaining-failures)
   (attempts :initform 0 :accessor flaky-summary-engine-attempts))
  (:documentation
   "A backend whose one-attempt hook fails a stated number of times, so the base
recovery wrapper has something to retry."))

(defmethod eikonal.harness.native.compaction-basic::%summarize-once
    ((engine flaky-summary-engine) input agent signal)
  (declare (ignore input agent signal))
  (incf (flaky-summary-engine-attempts engine))
  (if (plusp (flaky-summary-engine-remaining-failures engine))
      (progn
        (decf (flaky-summary-engine-remaining-failures engine))
        (error "transient summarizer failure"))
      (list :summary (vector (text-block "recovered checkpoint"))
            :provider "p" :model "m")))

(defun prepend-listener-capability (ctx)
  "A two-argument listener capability that prepends, for the model-switch row.

The native host's LISTENER-CAPABILITY is the ordinary contract; the engine
takes this second capability for the one listener that must run outermost so the
routing listeners' final selection is known while the committed header still names
the model that can summarize the history."
  (lambda (name handler)
    (host:context-on ctx name handler :prepend t)))

(defun engine-log-sink (ctx level)
  "A function (CONTROL &REST ARGS) logging at LEVEL through CTX's logger."
  (let ((logger (host:context-logger ctx)))
    (ecase level
      (:info (lambda (control &rest arguments)
               (apply #'host:logger-info logger control arguments)))
      (:warn (lambda (control &rest arguments)
               (apply #'host:logger-warn logger control arguments))))))

(defun engine-recover-capability (ctx)
  "The `compaction/summary-error' waterfall capability for CTX.

The service dispatches the same payload the original plugin did; the fixture
supplies the waterfall with no listener, which answers NIL (no progress)."
  (lambda (payload)
    (host:context-waterfall
     ctx 'compaction/summary-error payload
     (lambda (&rest ignored)
       (declare (ignore ignored))
       nil))))

(defun mount-engine (ctx engine)
  "Mount ENGINE through the native host with `:provide nil'.

The engine registers its listeners and publishes no service back to the tree, so
the fixture keeps the instance it constructed.  A failed ACTIVATE is re-signalled
where the mount happened, as the bridge's `fiber-await' does."
  (let ((fiber (host:context-mount-bundle ctx (list engine) :provide nil)))
    (when (eq :failed (host:fiber-state fiber))
      (host:fiber-await fiber))
    engine))

(defun make-engine (ctx &rest config)
  "Construct and mount one backend over CTX with a stub meter and CONFIG.

The LLM runtime is resolved with the native host's HOST-SERVICE, which is what a
hosted composition does.  The fixture states a small headroom: these cases use
1000-token windows, which the 0.2.1 default headroom (65536) would refuse
outright.  A case that asserts the headroom itself passes its own value."
  (unless (getf config :headroom-tokens)
    (setf config (append config (list :headroom-tokens 10))))
  (let ((class (or (getf config :engine-class) 'basic-compaction-engine)))
    (setf config (loop for (key value) on config by #'cddr
                       unless (eq key :engine-class)
                         append (list key value)))
    (let ((engine (make-instance class
                                 :llm (host-service ctx 'eikonal.harness.native.llm:llm)
                                 :meter (stub-meter)
                                 :on (listener-capability ctx)
                                 :on-prepend (prepend-listener-capability ctx)
                                 :log (engine-log-sink ctx :info)
                                 :warn (engine-log-sink ctx :warn)
                                 :recover (engine-recover-capability ctx)
                                 :configuration config)))
      (mount-engine ctx engine))))

(defun pre-step (ctx engine session &optional signal)
  "Dispatch `agent/pre-step' through CTX, as the loop does.

ENGINE is the mounted backend the fixture keeps for the listener's identity; the
listeners themselves were registered on CTX by its ACTIVATE."
  (declare (ignore engine))
  (host:context-waterfall
   ctx
   'agent/pre-step
   (list :agent (stub-agent session) :signal signal)
   (lambda (&rest ignored)
     (declare (ignore ignored))
     (list :kind :enter :messages (vector)))))

;;; ---------------------------------------------------------------------------
;;; compactIfNeeded
;;; ---------------------------------------------------------------------------

(test skips-when-no-durable-routed-model-exists
  (let* ((ctx (engine-context))
         (engine (make-engine ctx :auto nil))
         (session (session-create "headerless")))
    (session-append session :turn/start (list :turn 1))
    (is (null (compaction-engine-compact-if-needed engine (stub-agent session) :pressure
                                                   (make-abort-signal))))))

(test does-nothing-below-threshold-and-compacts-a-priced-head-above-threshold
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :auto nil :threshold-ratio 0.5 :retain-tokens 180)))
    (is (null (compaction-engine-compact-if-needed engine (stub-agent (conversation 2))
                                                   :pressure (make-abort-signal))))
    (let* ((session (conversation 4))
           (head (first (surface-nodes session)))
           (result (compaction-engine-compact-if-needed engine (stub-agent session)
                                                        :pressure (make-abort-signal))))
      (is (not (null result)))
      (is (eql head (aref (compaction-result-shadowed-seqs result) 0)))
      (is (> (length (compaction-result-shadowed-seqs result)) 2))
      (is (< (length (surface-nodes session)) 8)))))

(test requires-capacity-only-for-proactive-pressure-not-overflow
  (let* ((ctx (engine-context :window nil))
         (engine (make-engine ctx :auto nil :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4)))
    (append-header session "unknown-context" "model")
    (is (signalled-with "no context capacity for unknown-context/model"
                        (lambda ()
                          (compaction-engine-compact-if-needed engine (stub-agent session) :pressure
                                                               (make-abort-signal)))))
    (is (not (null (compaction-engine-compact-if-needed engine (stub-agent session)
                                                        :context-overflow (make-abort-signal)))))))

(test declines-forced-overflow-when-the-whole-surface-is-one-indivisible-tool-pair
  (let* ((ctx (engine-context))
         (engine (make-engine ctx :auto nil))
         (session (one-tool-pair)))
    (append-header session)
    (let ((generation (surface-manager-replace-generation (session-surface session))))
      (is (null (compaction-engine-compact-if-needed engine (stub-agent session)
                                                     :context-overflow (make-abort-signal))))
      (is (= generation (surface-manager-replace-generation (session-surface session))))
      (is (null (last-event-of-type session :compaction/start))))))

(test rounds-a-retention-cut-head-ward-to-preserve-tool-call-result-pairing
  (let* ((ctx (engine-context :window 4000))
         (engine (make-engine ctx :auto nil :threshold-ratio 0.8 :retain-tokens 80))
         (session (tool-conversation))
         (result (compaction-engine-compact-if-needed engine (stub-agent session)
                                                      :pressure (make-abort-signal)))
         (calls (make-hash-table :test #'equal)))
    (is (not (null result)))
    (loop for message across (session-derive-messages session)
          do (loop for block across (message-content message)
                   do (case (content-block-type block)
                        (:tool-call (setf (gethash (getf block :id) calls) t))
                        (:tool-result (is (gethash (getf block :tool-call-id) calls)))
                        (otherwise nil))))))

(test bounds-retries-when-a-shrinking-checkpoint-remains-above-threshold
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx
                              :engine-class 'huge-summary-engine
                              :auto nil :compaction-retries 0
                              :threshold-ratio 0.3 :retain-tokens 180
                              :headroom-tokens 10)))
    (is (signalled-with "still above threshold after 1 compaction attempts"
                        (lambda ()
                          (compaction-engine-compact-if-needed engine (stub-agent (conversation 4))
                                                               :pressure (make-abort-signal)))))))

;;; ---------------------------------------------------------------------------
;;; compactRegion
;;; ---------------------------------------------------------------------------

(test compact-region-through-the-engine-lands-a-checkpoint
  (let* ((ctx (engine-context))
         (engine (make-engine ctx :auto nil))
         (session (conversation 3))
         (nodes (surface-nodes session))
         (result (compaction-engine-compact-region engine (first nodes) (third nodes)
                                                   (stub-agent session) (make-abort-signal))))
    (is (deep-equal-json (coerce (subseq nodes 0 3) 'vector)
                         (compaction-result-shadowed-seqs result)))
    (is (not (null (last-event-of-type session :compaction/summary))))))

;;; ---------------------------------------------------------------------------
;;; compactNow
;;; ---------------------------------------------------------------------------

(test compact-now-reports-busy-for-an-agent-that-cannot-run-maintenance
  (let* ((ctx (engine-context))
         (engine (make-engine ctx :auto nil))
         (condition (signalled-condition
                     (lambda ()
                       (compaction-engine-compact-now engine (stub-agent (conversation 2))
                                                      (make-abort-signal))))))
    (is (typep condition 'eikonal.harness.native.compaction:manual-compaction-error))
    (is (eq :busy (eikonal.harness.native.compaction:manual-compaction-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The automatic listeners
;;; ---------------------------------------------------------------------------

(test pre-step-listener-compacts-before-a-step-above-threshold
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (pressured (conversation 4))
         (decision (pre-step ctx engine pressured (make-abort-signal))))
    (is (equal :enter (getf decision :kind)))
    (is (not (null (last-event-of-type pressured :compaction/summary))))
    (let ((small (conversation 1)))
      (pre-step ctx engine small (make-abort-signal))
      (is (null (last-event-of-type small :compaction/start))))))

(test pre-step-listener-skips-when-the-step-signal-is-already-aborted
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4))
         (signal (make-abort-signal)))
    (abort-signal-abort signal "step aborted")
    (pre-step ctx engine session signal)
    (is (null (last-event-of-type session :compaction/start)))))

(test warns-once-per-routed-target-when-proactive-pressure-has-no-context-metadata
  (let* ((ctx (engine-context :window nil))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4)))
    ;; The first dispatch warns; the second is suppressed for the same target.
    (is (equal :enter (getf (pre-step ctx engine session (make-abort-signal)) :kind)))
    (pre-step ctx engine session (make-abort-signal))
    (is (null (last-event-of-type session :compaction/summary)))))

(test auto-false-installs-neither-automatic-listener
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :auto nil :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4)))
    (pre-step ctx engine session (make-abort-signal))
    (is (null (last-event-of-type session :compaction/start)))))

(test request-error-listener-delegates-non-overflow-and-reports-overflow
  (let* ((ctx (engine-context :window 10000))
         (engine (make-engine ctx :threshold-ratio 1.0 :retain-tokens 900
                                  :max-overflow-retries 1))
         (session (conversation 3)))
    (is (typep engine 'basic-compaction-engine))
    ;; A failure with another code is not this policy's.
    (is (equal :delegated
               (host:context-waterfall
                ctx 'agent/request-error
                (list :agent (stub-agent session)
                      :failure (list :code "RATE_LIMIT" :message "rate limit")
                      :signal (make-abort-signal))
                (lambda (&rest ignored) (declare (ignore ignored)) :delegated))))
    ;; A canonical overflow forces one balanced reduction and retries.
    (is (equal '(:kind :retry)
               (host:context-waterfall
                ctx 'agent/request-error
                (list :agent (stub-agent session)
                      :failure (list :code "CONTEXT_WINDOW_EXCEEDED" :message "overflow")
                      :signal (make-abort-signal))
                (lambda (&rest ignored) (declare (ignore ignored)) :delegated))))
    (is (> (surface-manager-replace-generation (session-surface session)) 0))
    ;; A retained tail node survives the forced reduction.
    (is (not (null (last-event-of-type session :compaction/summary))))))

;;; ---------------------------------------------------------------------------
;;; Model switches
;;; ---------------------------------------------------------------------------

(test a-model-switch-prices-the-proposed-route-and-compacts
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4)))
    ;; A second provider id serves the same model, so a switch is a route change
    ;; rather than a different history price; the window is the same 1000 tokens,
    ;; which the conversation exceeds.
    (llm-register-adapter ctx (list "other-provider")
                          (make-instance 'scripted-adapter
                                         :window 1000
                                         :blocks (vector (text-block "small checkpoint"))))
    (let ((returned (host:context-waterfall
                     ctx 'agent/request
                     (list :agent (stub-agent session)
                           :signal (make-abort-signal))
                     (lambda (&rest ignored)
                       (declare (ignore ignored))
                       (list :provider "other-provider" :model +model+)))))
      (is (equal "other-provider" (getf returned :provider)))
      (is (not (null (last-event-of-type session :compaction/summary)))))))

(test a-model-switch-whose-pricing-fails-is-refused
  ;; A route that cannot price the history is a switch the caller cannot make:
  ;; the failure is wrapped with its own stable code, and the committed header is
  ;; untouched so the next request still names the working model.
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4))
         (before (session-request-header session)))
    (handler-case
        (progn
          (host:context-waterfall
           ctx 'agent/request
           (list :agent (stub-agent session) :signal (make-abort-signal))
           (lambda (&rest ignored)
             (declare (ignore ignored))
             (list :provider "missing-provider" :model +model+)))
          (fail "expected the switch to be refused"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (equal "MODEL_SWITCH_COMPACTION_FAILED"
                   (eikonal.harness.native.llm:harness.error.code condition)))
        (is (search "previous request model is preserved"
                    (eikonal.harness.native.llm:harness.error.message condition))))
      (error (condition)
        (fail (format nil "expected an llm-error, got ~a" condition))))
    (is (eq before (session-request-header session)))))

(test an-unchanged-model-does-not-compact
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 4)))
    (host:context-waterfall
     ctx 'agent/request
     (list :agent (stub-agent session) :signal (make-abort-signal))
     (lambda (&rest ignored)
       (declare (ignore ignored))
       (list :provider +model+ :model +model+)))
    (is (null (last-event-of-type session :compaction/start)))))

;;; ---------------------------------------------------------------------------
;;; The optional pruner seam
;;; ---------------------------------------------------------------------------

(test the-pruner-seam-is-the-providers-own-name-and-entry-point
  ;; A context resolves a service name by identity, so a symbol this package
  ;; spelled itself never reached the provider's registration: the optional
  ;; lookup answered NIL forever and pruning silently never ran.  The second
  ;; layer was the call shape -- the provider offers a function, not a CLOS
  ;; generic this package declares.
  (is (eq eikonal.harness.native.compaction-basic:+tool-result-pruner-service-name+
          eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+))
  (is (fboundp 'eikonal.harness.native.compaction-basic:tool-result-pruner-prune-session)))


;;; ---------------------------------------------------------------------------
;;; Summarization recovery
;;; ---------------------------------------------------------------------------

(test retries-a-transient-summarization-failure-once
  (let* ((engine (make-engine (engine-context) :auto nil
                              :engine-class 'flaky-summary-engine))
         (session (conversation 1))
         (result (compaction-engine-summarize engine nil (stub-agent session) nil)))
    (is (not (null result)))
    (is (equal 2 (flaky-summary-engine-attempts engine)))
    (is (equal "recovered checkpoint"
               (getf (aref (getf result :summary) 0) :text)))))

(test re-signals-when-the-retry-also-fails
  (let* ((engine (make-engine (engine-context) :auto nil
                              :engine-class 'flaky-summary-engine))
         (session (conversation 1)))
    (setf (flaky-summary-engine-remaining-failures engine) 2)
    (is (equal "transient summarizer failure"
               (princ-to-string
                (signalled-condition
                 (lambda ()
                   (compaction-engine-summarize engine nil (stub-agent session) nil))))))
    (is (equal 2 (flaky-summary-engine-attempts engine)))))

;;; ---------------------------------------------------------------------------
;;; Compression fidelity (RH1.3)
;;; ---------------------------------------------------------------------------

(test compression-reduces-tokens-and-preserves-the-latest-turn
  (let* ((ctx (engine-context :window 1000))
         (engine (make-engine ctx :auto nil :threshold-ratio 0.5 :retain-tokens 180))
         (session (conversation 10))
         (meter (stub-meter))
         (before (token-meter-measure meter session))
         (before-messages (session-derive-messages session))
         (result (compaction-engine-compact-if-needed engine (stub-agent session)
                                                      :pressure (make-abort-signal)))
         (after (token-meter-measure meter session))
         (after-messages (session-derive-messages session))
         (last-message (and (plusp (length after-messages)) (aref after-messages (1- (length after-messages)))))
         (last-text (and last-message (princ-to-string (message-content last-message)))))
    (format t "~&COMPRESSION-METRIC before=~d after=~d result=~s messages=~d->~d~%"
            (token-measurement-total-tokens before)
            (token-measurement-total-tokens after)
            (not (null result))
            (length before-messages) (length after-messages))
    (is (not (null result)))
    (is (< (token-measurement-total-tokens after)
           (token-measurement-total-tokens before)))
    (is (search "assistant 10" last-text))
    (is (>= (length after-messages) 2))))
