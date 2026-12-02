(defsystem "eikonal.harness.native.shell-env"
  :description "The trusted per-execution shell environment registry as a native service"
  :long-description
  "P3 migration of shell/shell-env.  The built-in `DSH_HOME', `DSH_SHELL', and
`DSH_SESSION_ID' facts, the contributor vocabulary and its registration checks,
the name-and-key ownership tables, the collection ordering, and the enumerable
listing are unchanged; the registration context and the row's configuration
become constructor arguments, and the plugin tail becomes a native service whose
activate keeps the disposer stack and whose deactivate runs it in reverse.

The legacy package stays loaded: the native class specializes its three generic
slot accessors and the framework's SERVICE-CTX so a consumer still importing the
legacy operations keeps working while the tree row is swapped, and the shared
service-name constant is imported rather than respelled.  The legacy REGISTER
keeps its effect-scoped ownership through that bridge, while the native REGISTER
owns its disposer on the service.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.shell.shell-env"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.session")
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
             (symbol-call '#:eikonal.harness.native.shell-env/tests '#:run-tests)))
