(defsystem "eikonal.harness.native.shell-env"
  :description "The trusted per-execution shell environment registry as a native service"
  :long-description
  "P3 migration of shell/shell-env.  The built-in `DSH_HOME', `DSH_SHELL', and
`DSH_SESSION_ID' facts, the contributor vocabulary and its registration checks,
the name-and-key ownership tables, the collection ordering, and the enumerable
listing are unchanged; the row's configuration becomes a constructor argument,
and the plugin tail becomes a native service whose activate keeps the disposer
stack and whose deactivate runs it in reverse.

Every name the registry owns is authored here: the service key
+SHELL-ENV-SERVICE-NAME+, the registry's slot accessors, the configuration
schema, the contributor vocabulary, and the condition family.  The retired
EIKONAL.HARNESS.SHELL.SHELL-ENV package is no longer a dependency, so there is one
spelling of the key, the accessors, and the conditions.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.shell-env/tests"))))

(defsystem "eikonal.harness.native.shell-env/tests"
  :description "FiveAM suite for the native shell environment registry"
  :depends-on ("eikonal.harness.native.shell-env"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.shell-env/tests '#:run-tests)))
