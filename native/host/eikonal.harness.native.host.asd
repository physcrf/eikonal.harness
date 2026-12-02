(defsystem "eikonal.harness.native.host"
  :description "The native runtime that replaces Cordis' context"
  :long-description
  "The next phase after the plugin migration: a native host object carrying a
service registry, a parent/root scope chain, scoped disposal, an event bus, a
logger, and an entry-tree loader.

The service protocol is EIKONAL.HARNESS.NATIVE.SERVICE, re-exported here rather
than redefined.  What this system adds is the runtime around it: CONTEXT-PROVIDE
and CONTEXT-GET resolve names through parent scopes; CONTEXT-EFFECT,
CONTEXT-ON, and CONTEXT-MOUNT-SERVICE acquire cleanup records on the scope's
fiber; CONTEXT-INJECT, CONTEXT-EMIT, CONTEXT-PARALLEL, and CONTEXT-WATERFALL are
the Cordis API native services already call.  MOUNT-TREE reads the same
`(:id :name :config :inject ...)' entry plists the Cordis loader reads, so a
driver can switch loaders without rewriting its rows.  INACTIVE-ENTRIES and
AUDIT-STARTUP-ENTRIES report which rows did not activate and why.

No dependency on cordis, cordis-loader, or a schema framework."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "conditions")
                             (:file "events")
                             (:file "logger")
                             (:file "fiber")
                             (:file "context")
                             (:file "lifecycle")
                             (:file "loader")
                             (:file "diagnostics"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.host/tests"))))

(defsystem "eikonal.harness.native.host/tests"
  :description "FiveAM suite for the native host runtime"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "context")
                             (:file "events")
                             (:file "lifecycle")
                             (:file "logger")
                             (:file "loader"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.host/tests '#:run-tests)))
