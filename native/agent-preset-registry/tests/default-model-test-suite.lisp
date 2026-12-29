;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   The module is mounted as a native service
;;;;     The source loads the Cordis plugin `agent-default-model-config' with a
;;;;     configuration plist.  Here MOUNT-AGENT-DEFAULT-MODEL constructs
;;;;     AGENT-DEFAULT-MODEL-SERVICE from the live settings instance and the
;;;;     composition entry, then mounts it through the native host with
;;;;     `:provide nil': the service registers its section through the settings
;;;;     seam, not through a tree key, so nothing is provided back.
;;;;
;;;;   The settings provider is resolved through the bridge
;;;;     The shared in-memory provider the settings testkit carries is mounted
;;;;     first, then read back with HOST-SERVICE — the same read a consumer and
;;;;     the tree's hosted rule perform.  The provider instance is what makes the
;;;;     native service's dependency a constructor argument.
;;;;
;;;; The source suite resolved the live service back from the context.  Here the
;;;; mount helper hands the constructed instance back instead, because
;;;; `:provide nil' deliberately leaves no tree key to resolve; every operation is
;;;; called on that instance, which is the behavioural read the source's
;;;; context-key lookup stood for.

(in-package #:eikonal.harness.native.agent-default-model/tests)

(def-suite default-model-suite
  :description "The default model selection: a composition entry layered under a live settings section, and the fallback when that provider detaches.")

(in-suite default-model-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-agent-default-model (ctx &key configuration settings)
  "Mount the native default-model service over CTX, as the tree's row does.

CONFIGURATION is the composition entry the row states; SETTINGS is the provider
instance the composition supplies, or NIL when it supplies none.  The service
provides nothing to the tree — its section is registered through the settings
seam — so the adapter mounts it with `:provide nil'.  Answers
\(VALUES SERVICE FIBER), the instance every operation is called on and the plugin
fiber whose disposal stops the service."
  (let* ((service (make-agent-default-model-service
                   :context ctx
                   :settings settings
                   :configuration
                   (make-selection-config (or configuration '()))))
         (fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list service) :provide nil))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    (values service fiber)))

(defun boot (&key (configuration (list :provider "deepseek-official"
                                       :model "deepseek-v4-flash")))
  "A context with a memory settings provider and the service under test.

The provider is mounted first because the service installs its section from the
injection that reaches it.  Answers the context, the provider, the provider's
fiber, and the live service, constructed from the resolved provider instance."
  (let ((ctx (make-context)))
    (multiple-value-bind (mounted settings-fiber)
        (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx)
      (declare (ignore mounted))
      (let ((settings (host-service ctx 'settings)))
        (multiple-value-bind (service fiber)
            (mount-agent-default-model ctx
                                       :configuration configuration
                                       :settings settings)
          (declare (ignore fiber))
          (list :ctx ctx
                :settings settings
                :settings-fiber settings-fiber
                :default-model service))))))

(defun shutdown (bench)
  "Dispose BENCH's whole context, as a case's last act."
  (fiber-dispose (context-fiber (getf bench :ctx))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests default-model-suite "Harness agent-default-model Common Lisp port")
