(defsystem "eikonal.harness.native.tool-bash-persistent"
  :description "The model-facing persistent bash tool as a native service"
  :long-description
  "P3 migration of shell/tool-bash-persistent.  One command at a time through an
owner-scoped persistent shell, with the command wrapped between two private markers
so its output, and only its output, is what the model reads back; a shell is
created on first use, kept live for that exact agent, reset whenever it exits,
times out, or is cancelled, and torn down when the owner or the service unloads.
The marker vocabulary, the output formatting, the owner-scoped table, the command
execution loop, and the tool definition are unchanged; the tool registry and the
terminal registry are constructor-injected instead of resolved from the context,
and the plugin tail becomes a native service whose activate keeps every disposer
and whose deactivate withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX.  The original is
one source file, so INDEX carries everything else: the marker vocabulary and the
output formatting, the owner-scoped shell table, the command execution loop, the
tool definition, and the native service."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-bash-persistent/tests"))))

(defsystem "eikonal.harness.native.tool-bash-persistent/tests"
  :description "FiveAM test suite for the native persistent-bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-bash-persistent"

               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.terminal-bash"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.util.json"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "format")
                             (:file "tool")
                             (:file "local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-bash-persistent/tests '#:run-tests)))
