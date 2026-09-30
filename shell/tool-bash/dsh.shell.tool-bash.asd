(defsystem "dsh.shell.tool-bash"
  :description "Common Lisp port of the harness model-facing bash tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-bash from TypeScript to Common Lisp.

The `bash' tool: the model-facing Consumer of the `ctx.shell' capability seam.  One
command runs in a fresh `bash -c' shell in the foreground, or — when
`run_in_background' is set — registers a process handle with `ctx.jobs' and returns
its id immediately.  Sandbox escalation is resolved through `ctx.approval' before
anything executes.

The components load in the order PACKAGE, ERRORS, RENDER, BACKGROUND, INDEX.  RENDER
shapes a finished run and an incremental background read into model-facing text;
BACKGROUND adapts a process handle into job hooks; INDEX carries the plugin, the
tool definition, and the call's argument and policy resolution.

The `dsh-tool-pwsh' family, which upstream shares this file's rendering and
escalation choreography with, is not ported (LOG.MD §4.3).  `@deepseek-ai/dsh-brand'
and `@deepseek-ai/dsh-invariants' are recorded as not ported throughout this
repository and have no counterpart here."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.shell.shell"
               "dsh.shell.shell-env"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.jobs.jobs"
               "dsh.util.timeout"
               "dsh.util.home-paths"
               "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "render")
                             (:file "background")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.shell.tool-bash/tests"))))

(defsystem "dsh.shell.tool-bash/tests"
  :description "FiveAM test suite for the model-facing bash tool port"
  :depends-on ("dsh.shell.tool-bash"
               "dsh.shell.shell"
               "dsh.shell.shell-env"
               "dsh.shell.bash-local"
               "dsh.subprocess.subprocess"
               "dsh.subprocess.subprocess-local"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.session.session-projection"
               "dsh.jobs.jobs"
               "dsh.jobs.jobs-local"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.util.timeout"
               "dsh.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "render")
                             (:file "background")
                             (:file "tool")
                             (:file "sandbox")
                             (:file "recording"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.shell.tool-bash/tests '#:run-tests)))