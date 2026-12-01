(defsystem "eikonal.harness.shell.tool-bash-persistent"
  :description "Common Lisp port of the harness persistent-bash model-facing tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-bash-persistent from TypeScript to Common Lisp.

The `bash' tool: one command at a time through an owner-scoped persistent shell,
with the command wrapped between two private markers so its output, and only its
output, is what the model reads back.  A shell is created on first use, kept
live for that exact agent, reset whenever it exits, times out, or is cancelled,
and torn down when the plugin or the owner unloads.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX.  The original is
one source file, so INDEX carries everything else: the marker vocabulary and the
output formatting, the owner-scoped shell table, the command execution loop, the
tool definition, and the plugin.

`eikonal.harness.terminal.terminal' is a dependency because a shell IS a PTY session there:
this module spawns, sends to, reads, and kills exactly what that registry owns.
`eikonal.harness.core.tools' supplies DEFINE-TOOL and the registry a tool is registered in,
`eikonal.harness.core.agent' the owner a shell belongs to, `eikonal.harness.core.session' the session
whose cwd seeds a spawned shell, `eikonal.harness.util.timeout' the per-command deadline, and
`eikonal.harness.util.crypto' the marker nonce — the original's `randomUUID'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.core.tools"
               "eikonal.harness.terminal.terminal"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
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
  :in-order-to ((test-op (test-op "eikonal.harness.shell.tool-bash-persistent/tests"))))

(defsystem "eikonal.harness.shell.tool-bash-persistent/tests"
  :description "FiveAM test suite for the persistent-bash tool port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.shell.tool-bash-persistent"
               "eikonal.harness.terminal.terminal"
               "eikonal.harness.terminal.terminal-bash"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.subprocess.subprocess-local"
               "eikonal.harness.util.json"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.util.timeout"
               "cordis"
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
             (symbol-call '#:eikonal.harness.shell.tool-bash-persistent/tests '#:run-tests)))
