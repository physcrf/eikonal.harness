(defsystem "eikonal.harness.native.command-goal"
  :description "The /goal command as a native service"
  :long-description
  "P3 migration of goal/command-goal.  The grammar, renderers, and executor are
unchanged; registration moves to a native service whose command registry is
injected and whose context is the lookup base the executor closes over."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.command-goal/tests"))))

(defsystem "eikonal.harness.native.command-goal/tests"
  :description "FiveAM suite for the native /goal command"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.native.attachment"
               "eikonal.harness.test-support.goal-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.command-goal"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-goal/tests '#:run-tests)))
