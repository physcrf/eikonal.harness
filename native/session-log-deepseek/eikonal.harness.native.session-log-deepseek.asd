(defsystem "eikonal.harness.native.session-log-deepseek"
  :description "The incremental DeepSeek session log as a native service"
  :long-description
  "P3 migration of session/session-log-deepseek.  The wire translation, the
acceptance fold, and the request-field contribution are unchanged; the plugin
class becomes SESSION-LOG-DEEPSEEK-SERVICE, the session store is a constructor
argument, and the registration context is the instance's own slot.  ACTIVATE
resolves the configuration, registers the field, and keeps its disposer;
DEACTIVATE withdraws it."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.util.json"
               "eikonal.harness.native.deepseek-llm-api-extensions")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-log-deepseek/tests"))))

(defsystem "eikonal.harness.native.session-log-deepseek/tests"
  :description "FiveAM suite for the native session-log DeepSeek service"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.native.session-log-deepseek"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.deepseek-llm-api-extensions"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-log-deepseek/tests '#:run-tests)))
