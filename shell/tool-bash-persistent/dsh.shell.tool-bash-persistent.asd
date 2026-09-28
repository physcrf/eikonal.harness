(defsystem "dsh.shell.tool-bash-persistent"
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

`dsh.terminal.terminal' is a dependency because a shell IS a PTY session there:
this module spawns, sends to, reads, and kills exactly what that registry owns.
`dsh.core.tools' supplies DEFINE-TOOL and the registry a tool is registered in,
`dsh.core.agent' the owner a shell belongs to, `dsh.core.session' the session
whose cwd seeds a spawned shell, `dsh.util.timeout' the per-command deadline, and
`dsh.util.crypto' the marker nonce — the original's `randomUUID'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.tools"
               "dsh.terminal.terminal"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.shell.tool-bash-persistent/tests"))))

(defsystem "dsh.shell.tool-bash-persistent/tests"
  :description "FiveAM test suite for the persistent-bash tool port"
  :depends-on ("dsh.shell.tool-bash-persistent"
               "dsh.terminal.terminal"
               "dsh.terminal.terminal-bash"
               "dsh.subprocess.subprocess"
               "dsh.subprocess.subprocess-local"
               "dsh.util.json"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.session.session-projection"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.util.timeout"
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
             (symbol-call '#:dsh.shell.tool-bash-persistent/tests '#:run-tests)))
