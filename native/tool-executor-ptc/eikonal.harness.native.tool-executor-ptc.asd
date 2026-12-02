(defsystem "eikonal.harness.native.tool-executor-ptc"
  :description "PTC execution selection as a native service"
  :long-description
  "P3 migration of core/tool-executor-ptc.  The `ptc-executor' class is unchanged:
it presents the single `run_code' transport, describes only that transport, and
executes through the shared batch scheduler.  The Cordis plugin tail becomes a
PTC-TOOL-EXECUTOR-SERVICE: the tool registry and the row's overlap cap are
constructor arguments, ACTIVATE selects the executor with TOOL-RUNTIME-SET-
EXECUTOR and keeps the disposer, and DEACTIVATE runs it, leaving no executor
behind.

The PTC runtime is no longer an injection on this row, because a native service's
dependencies are native service names and the provider is still a Cordis service;
the composition mounts the provider beside this row, and the registry's
REQUIRE-PTC-RUNTIME keeps refusing prompt assembly or `run_code' execution
without one."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-executor-ptc/tests"))))

(defsystem "eikonal.harness.native.tool-executor-ptc/tests"
  :description "FiveAM suite for the native PTC executor service"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-executor-ptc"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.test-support.ptc-runtime-testkit"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-executor-ptc/tests
                          '#:run-tests)))
