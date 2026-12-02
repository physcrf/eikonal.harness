(defsystem "eikonal.harness.native.tool-goal"
  :description "The model-facing goal tools as a native service"
  :long-description
  "P3 migration of goal/tool-goal.  The three tool definitions, their presentation,
and the shared policy section are unchanged; the composition context is injected
and the registration's disposers are withdrawn on deactivate."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "authority")
                             (:file "wrapup")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-goal/tests"))))

(defsystem "eikonal.harness.native.tool-goal/tests"
  :description "FiveAM suite for the native goal tools"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.goal-testkit"
               "eikonal.harness.native.tool-goal"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support.agent-loop-testkit"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-goal/tests '#:run-tests)))
