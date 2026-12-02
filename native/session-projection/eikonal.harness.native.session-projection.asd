(defsystem "eikonal.harness.native.session-projection"
  :description "The session-projection registry and its drive as a native service"
  :long-description
  "P3 migration of session/session-projection.  The merge-extensible projection
tables, the state-driven computation unit, and the `session-projections' registry
are unchanged; the registry's plugin tail becomes
SESSION-PROJECTION-REGISTRY, a plain DEFINE-SERVICE class that implements the same
protocol functions as generic functions instead of a `cordis:service'.  The host's
listener capability is a constructor argument, ACTIVATE subscribes to the two
session events and keeps both disposers, and DEACTIVATE runs them in reverse.
A registration still belongs to the caller's context through CONTEXT-EFFECT; no
service is resolved through `cordis:context-get'.  The composition's row provides
the instance under the consumer-visible
EIKONAL.HARNESS.SESSION.SESSION-PROJECTION:+SESSION-PROJECTIONS-SERVICE-NAME+ through the
adapter's `:provide' alist.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-projection/tests"))))

(defsystem "eikonal.harness.native.session-projection/tests"
  :description "FiveAM suite for the native session-projection registry"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "cordis"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-projection/tests '#:run-tests)))
