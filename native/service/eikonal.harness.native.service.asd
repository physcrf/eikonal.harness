(defsystem "eikonal.harness.native.service"
  :description "Native service protocol: objects, constructor injection, lifecycle"
  :long-description
  "P1 of docs/native-roadmap.md.  The native service protocol starts here, with the
smallest piece that everything else composes on: a service is a CLOS object, its
dependencies are names it declares, and the context owns the start order.

The four lifecycle generic functions are ACTIVATE, DEACTIVATE, MIGRATE-STATE, and
RELOAD-SERVICE.  A failed start rolls back the services that already started; a
reload keeps object identity so a dependent never re-resolves a name.  There is no
registry lookup by string, no runtime config resolution, and no plugin-specific
hook in this system — those arrive in later P1 slices."
  :version "1.0.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "service")
                             (:file "context"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.service/tests"))))

(defsystem "eikonal.harness.native.service/tests"
  :description "FiveAM suite for the native service protocol"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.service/tests '#:run-tests)))
