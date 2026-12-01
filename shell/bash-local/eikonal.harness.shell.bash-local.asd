(defsystem "eikonal.harness.shell.bash-local"
  :description "Common Lisp port of the harness local bash executor"
  :long-description
  "Port of @deepseek-ai/dsh-bash-local from TypeScript to Common Lisp.

Local service provider for the bash capability seam over the subprocess seam.
Public commands run as `bash -c' through `ctx.subprocess'; subclasses may reuse the
same mechanics with an explicit argv.  This executor owns command defaulting,
deadlines and cause classification, the model-friendly terminal environment, and
the model-facing stdout/stderr merge for background reads.

The components load in the order PACKAGE, ERRORS, CONFIG, PROCESS, INDEX.  ERRORS
comes first because it holds the condition family; CONFIG carries the defaults, the
schema, and the two config assertions; PROCESS carries the background handle and its
settlement; INDEX is the executor service and its run/start paths.

`eikonal.harness.subprocess.subprocess' is the seam this executor spawns through,
`eikonal.harness.util.timeout' supplies the deadline and the cause classification,
`eikonal.harness.native.settings' the optional `bash' settings section, and `schemastery' the
configuration schema.  SBCL's threads are used to mirror the original's
`done.then(...)' settlement continuation on a background handle."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.shell.shell"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.native.settings"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "process")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.shell.bash-local/tests"))))

(defsystem "eikonal.harness.shell.bash-local/tests"
  :description "FiveAM test suite for the local bash executor port"
  :depends-on ("eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.shell.bash-local"
               "eikonal.harness.shell.shell"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.native.settings"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "executor")
                             (:file "settings"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.shell.bash-local/tests '#:run-tests)))
