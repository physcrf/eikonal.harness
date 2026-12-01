(defsystem "eikonal.harness.shell.tool-bash"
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
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.shell.shell"
               "eikonal.harness.shell.shell-env"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.json"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "render")
                             (:file "background")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.shell.tool-bash/tests"))))

(defsystem "eikonal.harness.shell.tool-bash/tests"
  :description "FiveAM test suite for the model-facing bash tool port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat" "eikonal.harness.shell.tool-bash"
               "eikonal.harness.shell.shell"
               "eikonal.harness.shell.shell-env"
               "eikonal.harness.shell.bash-local"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.subprocess.subprocess-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.jobs.jobs-local"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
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
             (symbol-call '#:eikonal.harness.shell.tool-bash/tests '#:run-tests)))
