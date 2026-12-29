;;;; default-model.lisp --- the default selection over a real settings provider
;;;;
;;;; One test per upstream `it' in `agent-default-model.spec.ts'.  What the
;;;; service owes its caller: the composition entry always resolves, a mounted
;;;; provider's user layer is layered over it live, a wholesale save clears what
;;;; it does not restate, and losing the provider falls back to the entry rather
;;;; than stranding the last user value.
;;;;
;;;; The provider is the native settings service, mounted through the shared
;;;; testkit; the service under test is the native instance the fixture
;;;; constructed from it.

(in-package #:eikonal.harness.native.agent-default-model/tests)

(in-suite default-model-suite)

(test resolves-the-user-layer-over-the-composition-entry
  (let* ((bench (boot))
         (model (getf bench :default-model)))
    (is (equal (list :provider "deepseek-official" :model "deepseek-v4-flash")
               (agent-default-model-current-selection model)))
    (agent-default-model-save-selection
     model (list :provider "acme-gateway" :model "acme-large" :reasoning-effort "high"))
    (is (equal (list :provider "acme-gateway" :model "acme-large" :reasoning-effort "high")
               (agent-default-model-current-selection model)))
    (shutdown bench)))

(test clears-a-stored-effort-when-the-saved-selection-has-none
  (let* ((bench (boot))
         (model (getf bench :default-model)))
    (agent-default-model-save-selection
     model (list :provider "acme-gateway" :model "acme-large" :reasoning-effort "high"))
    (agent-default-model-save-selection
     model (list :provider "acme-gateway" :model "acme-plain"))
    ;; A wholesale replace with no effort re-inherits none rather than keeping the
    ;; value the previous save stored.
    (is (equal (list :provider "acme-gateway" :model "acme-plain")
               (agent-default-model-current-selection model)))
    (shutdown bench)))

(test layers-a-hand-written-partial-section-over-the-entry
  (let* ((bench (boot))
         (model (getf bench :default-model)))
    (settings-replace (host-service (getf bench :ctx) 'settings)
                      +settings-ns+ (list :model "deepseek-reasoner"))
    ;; The provider the section does not restate still comes from the entry.
    (is (equal (list :provider "deepseek-official" :model "deepseek-reasoner")
               (agent-default-model-current-selection model)))
    (shutdown bench)))

(test falls-back-to-the-composition-entry-when-the-settings-provider-detaches
  (let* ((bench (boot))
         (model (getf bench :default-model)))
    (agent-default-model-save-selection
     model (list :provider "acme-gateway" :model "acme-large"))
    (is (equal "acme-gateway" (getf (agent-default-model-current-selection model) :provider)))
    (fiber-dispose (getf bench :settings-fiber))
    (is (equal (list :provider "deepseek-official" :model "deepseek-v4-flash")
               (agent-default-model-current-selection model)))
    (shutdown bench)))

(test keeps-the-composition-entry-when-no-settings-provider-is-mounted
  (let ((ctx (make-context)))
    (multiple-value-bind (model fiber)
        (mount-agent-default-model ctx
                                   :configuration (list :provider "p" :model "m"))
      (declare (ignore fiber))
      ;; The write has nowhere to go, so it is skipped rather than failing, and the
      ;; entry stands.
      (agent-default-model-save-selection model (list :provider "other" :model "other"))
      (is (equal (list :provider "p" :model "m")
                 (agent-default-model-current-selection model))))
    (fiber-dispose (context-fiber ctx))))

(test reads-a-selection-config-object
  (let* ((plist (list :provider "p" :model "m" :reasoning-effort "high"))
         (config (make-selection-config plist)))
    (is (typep config 'selection-config))
    (is (equal "p" (selection-config-provider config)))
    (is (equal "m" (selection-config-model config)))
    (is (equal "high" (selection-config-reasoning-effort config)))
    (is (null (selection-config-reasoning-effort
               (make-selection-config (list :provider "p" :model "m")))))))

(defun eikonal.harness.native.agent-preset-registry/tests::run-tests ()
  "Run the registry, integration and default-model suites."
  (let ((registry (run 'eikonal.harness.native.agent-preset-registry/tests::agent-preset-registry-suite))
        (integration (run 'eikonal.harness.native.agent-preset-integration/tests::agent-preset-integration-suite))
        (default-model (run 'eikonal.harness.native.agent-default-model/tests::default-model-suite))
        (instructions (progn (funcall (symbol-function (find-symbol "RUN-TESTS" "EIKONAL.HARNESS.NATIVE.AGENT-INSTRUCTIONS/TESTS"))) t)))
    (explain! registry)
    (explain! integration)
    (explain! default-model)
    (unless (and (results-status registry) (results-status integration)
                 (results-status default-model) instructions)
      (error "agent-preset tests failed."))))
