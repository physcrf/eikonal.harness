(defsystem "eikonal.harness.native.tool-terminal"
  :description "The six persistent terminal tools as a native service"
  :long-description
  "P3 migration of experimental/tool-terminal.  The bounded UTF-8 renderers are
unchanged; the six tools, their configuration, and the `tool:pty' prompt
guidance are registered by a plain DEFINE-SERVICE class.

TOOL-TERMINAL-SERVICE takes the registration context, the terminals seam, the
tool registry, the optional working-directory seam, the optional prompt registry,
and the row configuration as constructor arguments, so no tool body resolves a
service through `cordis:context-get' or the reflection store.  ACTIVATE resolves
the configuration, registers the six tools and the guidance, and keeps every
disposer; DEACTIVATE withdraws them in reverse.

The components load in the order PACKAGE, RENDER, TOOLS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "uiop"
               "eikonal.harness.native.service"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "render")
                             (:file "tools"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-terminal/tests"))))

(defsystem "eikonal.harness.native.tool-terminal/tests"
  :description "FiveAM test suite for the terminal renderers and tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.tool-terminal"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.tools"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-terminal/tests '#:run-tests)))
