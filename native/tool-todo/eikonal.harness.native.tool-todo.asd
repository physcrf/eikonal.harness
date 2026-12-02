(defsystem "eikonal.harness.native.tool-todo"
  :description "The native todo_write tool: config object and service"
  :long-description
  "P2's first slice (docs/native-roadmap.md): one capability written on the
native kernel.  The configuration is a DEFCONFIG object, the tool body lives in
a service, and registration goes through an injected registry and an opaque
registration context, so this system uses no container symbol.

The session projection the ported todo tool also contributes is out of scope for
this slice; the slice proves the native path (config -> service -> registered
tool -> executed call) before more of the capability moves."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-todo/tests"))))

(defsystem "eikonal.harness.native.tool-todo/tests"
  :description "FiveAM suite for the native todo_write tool"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-todo"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-todo/tests '#:run-tests)))
