(defsystem "eikonal.harness.native.llm-retry"
  :description "Provider-routed model-request recovery as a native service"
  :long-description
  "P3 migration of llm/llm-retry.  The retry policy, projection unit, and recovery
environment are unchanged; the projection registry and the logger are injected, and
the projection handle plus the abort lifetime belong to the service instance."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "retry")
                             (:file "plugin"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.llm-retry/tests"))))

(defsystem "eikonal.harness.native.llm-retry/tests"
  :description "FiveAM suite for the native llm-retry service"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.llm-retry"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.system-prompt"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "retry")
                             (:file "plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.llm-retry/tests '#:run-tests)))
