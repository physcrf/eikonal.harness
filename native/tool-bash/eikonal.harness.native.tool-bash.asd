(defsystem "eikonal.harness.native.tool-bash"
  :description "The model-facing bash tool as a native service"
  :long-description
  "P3 migration of shell/tool-bash.  The `bash' tool definition, its parameter and
output schemas, the argument checks, the foreground/background split, the
escalation choreography, and the two model-facing renderers are unchanged; the
tool registry, the prompt registry, the shell executor, the shell-env registry,
and the optional sandbox-policy resolver, job registry, and approval service are
constructor-injected instead of resolved from the context, and the plugin tail
becomes a native service whose activate keeps every disposer and whose deactivate
withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, RENDER, BACKGROUND, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell-env"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.jobs"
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-bash/tests"))))

(defsystem "eikonal.harness.native.tool-bash/tests"
  :description "FiveAM test suite for the native model-facing bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-bash"

               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell-env"
               "eikonal.harness.native.bash-local"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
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
             (symbol-call '#:eikonal.harness.native.tool-bash/tests '#:run-tests)))
