(defsystem "eikonal.harness.subagent.subagent-spawn-in-process"
  :description "Common Lisp port of the in-process spawn subagent backend"
  :long-description
  "Port of @deepseek-ai/dsh-subagent-spawn-in-process from TypeScript to Common
Lisp.  The module registers one SUBAGENT-PROVIDER on the seam's runtime under a
configuration-named key, and answers every one-shot start through the shared
in-process driver.

Two port-local differences are recorded in the file header: the provider is a
seam plist whose START and PREPARE-CONTINUABLE are ordinary functions, where the
original's provider is a class whose methods are those two operations; and the
continuable contribution answers a plist instead of a promise, because the port
drives continuable creation synchronously."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.subagent.subagent")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.subagent.subagent-spawn-in-process/tests"))))

(defsystem "eikonal.harness.subagent.subagent-spawn-in-process/tests"
  :description "FiveAM test suite for the in-process spawn subagent backend port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.subagent.subagent-spawn-in-process"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.jobs"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "provider"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.subagent.subagent-spawn-in-process/tests '#:run-tests)))
