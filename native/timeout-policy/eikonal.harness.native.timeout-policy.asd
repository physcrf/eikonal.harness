(defsystem "eikonal.harness.native.timeout-policy"
  :description "The cooperative tool-call timeout enforcer as a native service"
  :long-description
  "Port of guard/timeout-policy.  A tool's declared `timeout-ms' arms a deadline
on the execution signal, the body is expected to stop cooperatively, and only a
deadline that fired first replaces the result with the structured TOOL_TIMEOUT.
B3 adds a default dispatch budget: a tool that declares no `timeout-ms' gets
+default-dispatch-timeout-ms+ (10 minutes), so no dispatch waits forever; pass
:default-timeout-ms nil to restore the old no-deadline behaviour.  What changed
from TS is registration: the registry and the listener capability arrive as
constructor arguments."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.timeout-policy/tests"))))

(defsystem "eikonal.harness.native.timeout-policy/tests"
  :description "FiveAM suite for the native timeout policy"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.timeout-policy"

               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.timeout-policy/tests '#:run-tests)))
