(defsystem "eikonal.harness.native.subagent-fork-in-process"
  :description "The in-process fork subagent backend as a native service"
  :long-description
  "P3 migration of subagent/subagent-fork-in-process.  The completed-turn prefix
rule and the provider it registers are unchanged; the subagent runtime is a
constructor argument instead of a context lookup, and the plugin tail becomes a
native service whose activate keeps the registration's disposer and whose
deactivate withdraws it."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.subagent-fork-in-process/tests"))))

(defsystem "eikonal.harness.native.subagent-fork-in-process/tests"
  :description "FiveAM suite for the native in-process fork subagent backend"
  :depends-on ("eikonal.harness.native.subagent-fork-in-process"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support.subagent-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.jobs"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "provider"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.subagent-fork-in-process/tests '#:run-tests)))
