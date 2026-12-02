(defsystem "eikonal.harness.shell.shell-env"
  :description "Common Lisp port of the harness shell environment registry plugin"
  :long-description
  "Port of @deepseek-ai/dsh-shell-env from TypeScript to Common Lisp.

The `ctx.shellEnv` registry of trusted, per-execution `DSH_*` variables consumed by
the model-facing shell tools.  Built-in shell facts are owned by the registry
itself while plugins can register additional, enumerable facts with effect-scoped
disposal.

The components load in the order PACKAGE, ERRORS, INDEX.  The original is one
source file, so INDEX carries the configuration, the contributor vocabulary, the
registry service, and the plugin.

`eikonal.harness.native.shell' is a dependency because the managed-environment prefix and
vocabulary belong to that seam and are re-exported here.  `eikonal.harness.util.home-paths'
supplies the harness-home resolution the built-in `DSH_HOME' fact is built from,
`eikonal.harness.native.agent' and `eikonal.harness.core.session' the calling session whose id becomes
`DSH_SESSION_ID', and `schemastery' the configuration schema."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.shell"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.shell.shell-env/tests"))))

(defsystem "eikonal.harness.shell.shell-env/tests"
  :description "FiveAM test suite for the shell environment registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.shell.shell-env"
               "eikonal.harness.native.shell"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.session"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.shell.shell-env/tests '#:run-tests)))
