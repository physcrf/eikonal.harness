;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The smallest real settings provider — one in-memory document, always
;;;; writable — and a boot that mounts it under the service.  A provider lives in
;;;; tests/ for the same reason the settings seam's own suite keeps one there:
;;;; production providers live in their own packages.

(in-package #:eikonal.harness.core.agent-default-model/tests)

(def-suite default-model-suite
  :description "The default model selection: a composition entry layered under a live settings section, and the fallback when that provider detaches.")

(in-suite default-model-suite)

;;; ---------------------------------------------------------------------------
;;; The settings provider
;;; ---------------------------------------------------------------------------
;;; The base class pins the name every provider registers under, so a subclass is
;;; reachable as the `settings' seam without saying so.

(cordis:defservice memory-settings (settings)
    ((persisted :initform '() :accessor memory-settings-persisted))
  :documentation
  "In-memory settings provider: one document, seeded from the plugin config.

The configuration's `:doc' is the raw document; the base class caches it, and
PERSIST records the write so a case can read back what was stored.")

(defmethod settings-provider-writable-p ((provider memory-settings))
  (declare (ignore provider))
  t)

(defmethod settings-provider-load ((provider memory-settings))
  "The configured document, detached so the caller cannot reach into the cache."
  (eikonal.harness.settings.settings::detach (getf (cordis:service-config provider) :doc)))

(defmethod settings-provider-persist ((provider memory-settings) ns section)
  "Record the write; the base class has already cached the section."
  (setf (memory-settings-persisted provider)
        (append (memory-settings-persisted provider)
                (list (list :ns ns :section section))))
  (values))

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
  (let* ((ctx (make-context))
         (settings-fiber (load-plugin ctx 'memory-settings '())))
    (load-plugin ctx 'agent-default-model-config
                 (list :provider "deepseek-official" :model "deepseek-v4-flash"))
    (list :ctx ctx
          :settings-fiber settings-fiber
          :default-model (context-get ctx +default-model-service-name+))))

(defun shutdown (bench)
  "Dispose BENCH's whole context, as a case's last act."
  (fiber-dispose (context-fiber (getf bench :ctx))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'default-model-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-default-model Common Lisp port~%" passed)
    (unless passed
      (error "The harness agent-default-model test suite failed."))
    passed))