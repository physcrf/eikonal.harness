(defsystem "eikonal.harness.shell.bash-sandbox"
  :description "Common Lisp port of the harness sandbox-consuming bash executor"
  :long-description
  "Port of @deepseek-ai/dsh-bash-sandbox from TypeScript to Common Lisp.

Sandbox-consuming bash executor: it wraps the exact local bash argv through
`ctx.sandbox', inherits local process mechanics, and reports the selected mode,
enforcement, and denial facts.  Positive runner-executable evidence identifies a
broken confinement runner: foreground calls throw SANDBOX_UNAVAILABLE, while
background processes carry `runnerFailed'; other provider rejections retain
stage-neutral local-executor semantics.

The components load in the order PACKAGE, HELPERS, INDEX.  HELPERS carries the
shell-result projection over the shared sandbox diagnostics; INDEX is the executor,
its per-process fact table, and the run/start paths that wrap argv.

`eikonal.harness.shell.bash-local' is the executor this one extends, `eikonal.harness.sandbox.sandbox' the
confinement seam and its diagnostics, `eikonal.harness.sandbox.sandbox-policy' the deployment
default mode, and `eikonal.harness.subprocess.subprocess' the executable-lookup refusal a broken
runner surfaces through."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.shell.shell"
               "eikonal.harness.shell.bash-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.subprocess.subprocess")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "helpers")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.shell.bash-sandbox/tests"))))

(defsystem "eikonal.harness.shell.bash-sandbox/tests"
  :description "FiveAM test suite for the sandbox bash executor port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.shell.bash-sandbox"
               "eikonal.harness.shell.shell"
               "eikonal.harness.shell.bash-local"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.llm.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "helpers")
                             (:file "executor"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.shell.bash-sandbox/tests '#:run-tests)))
