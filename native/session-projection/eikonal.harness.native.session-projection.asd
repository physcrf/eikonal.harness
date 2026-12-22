(defsystem "eikonal.harness.native.session-projection"
  :description "The session-projection registry and its drive as a native service"
  :long-description
  "Port of session/session-projection.  The merge-extensible projection
tables, the state-driven computation unit, and the `session-projections' registry
are unchanged; the registry's plugin tail becomes
SESSION-PROJECTION-REGISTRY, a plain DEFINE-SERVICE class that implements the same
protocol functions as generic functions instead of a a framework service.  The host's
listener capability is a constructor argument, ACTIVATE subscribes to the two
session events and keeps both disposers, and DEACTIVATE runs them in reverse.
A registration still belongs to the caller's context through CONTEXT-EFFECT; no
service is resolved through a context lookup.  The composition's row provides
the instance under the consumer-visible
EIKONAL.HARNESS.SESSION.SESSION-PROJECTION:+SESSION-PROJECTIONS-SERVICE-NAME+ through the
adapter's `:provide' alist.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.native.session"
               ;; merged from native/session-projection-cache (RH3.4): the cache
               ;; is the persisted half of this projection seam.
               "cosmokit"
               "eikonal.harness.native.config"
               "eikonal.harness.native.storage")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index")
                             ;; merged from native/session-projection-cache:
                             ;; package, then errors/spec, then the service.
                             (:file "session-projection-cache-package")
                             (:file "session-projection-cache-errors")
                             (:file "session-projection-cache-spec")
                             (:file "session-projection-cache-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-projection/tests"))))

(defsystem "eikonal.harness.native.session-projection/tests"
  :description "FiveAM suite for the native session-projection registry"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.session-projection"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.host"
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

(defsystem "eikonal.harness.native.session-projection/session-projection-cache.tests"
  :description "FiveAM suite for the persisted projection cache merged into session-projection"
  :depends-on ("eikonal.harness.native.session-projection"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "session-projection-cache-package")
                             (:file "session-projection-cache-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-projection-cache/tests
                          '#:run-tests)))
