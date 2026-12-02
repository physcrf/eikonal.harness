(defsystem "eikonal.harness.experimental.tool-terminal"
  :description "Common Lisp port of the tool-terminal renderers"
  :long-description
  "Port of @deepseek-ai/dsh-tool-terminal from TypeScript to Common Lisp.

RENDER.LISP is ported: every model-facing acknowledgement (spawn, settled send,
incremental send read, historical page, live-session list), each bounded by a
UTF-8 byte budget with a truncation marker and character-safe cuts.

TOOLS.LISP is the six tools themselves: their names, descriptions, parameters,
output schemas, the plugin configuration, the prompt guidance, and the execute
paths calling the terminals seam.  A background send is refused, because the jobs
service it needs is not part of this module.

Components load in the order PACKAGE, RENDER, TOOLS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.terminal.terminal"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "render")
                             (:file "tools"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.tool-terminal/tests"))))

(defsystem "eikonal.harness.experimental.tool-terminal/tests"
  :description "FiveAM test suite for the terminal renderers"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.tool-terminal" "eikonal.harness.terminal.terminal"
               "cordis" "eikonal.harness.util.json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.tool-terminal/tests '#:run-tests)))
