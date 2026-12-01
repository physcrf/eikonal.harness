;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The shared in-memory provider the settings testkit carries, mounted through
;;;; the adapter under the consumer-visible service key.  The seam's own suite
;;;; keeps the production providers; this one is only for the composition.

(in-package #:eikonal.harness.core.agent-default-model/tests)

(def-suite default-model-suite
  :description "The default model selection: a composition entry layered under a live settings section, and the fallback when that provider detaches.")

(in-suite default-model-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe the failure calls FIBER-AWAIT,
;;; which rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun boot ()
  "A context with a memory settings provider and the service under test.

The provider is mounted first because the service installs its section from the
injection that reaches it.  Answers the context, the provider's fiber, and the
live service, read by the name a consumer would use."
  (let ((ctx (make-context)))
    (multiple-value-bind (provider settings-fiber)
        (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx)
      (declare (ignore provider))
      (load-plugin ctx 'agent-default-model-config
                   (list :provider "deepseek-official" :model "deepseek-v4-flash"))
      (list :ctx ctx
            :settings-fiber settings-fiber
            :default-model (context-get ctx +default-model-service-name+)))))

(defun shutdown (bench)
  "Dispose BENCH's whole context, as a case's last act."
  (fiber-dispose (context-fiber (getf bench :ctx))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests default-model-suite "Harness agent-default-model Common Lisp port")
