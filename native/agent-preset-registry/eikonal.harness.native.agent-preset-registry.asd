(defsystem "eikonal.harness.native.agent-preset-registry"
  :description "The declared agent-preset registry as a native service"
  :long-description
  "P3 migration of preset/agent-preset-registry.  The client payloads, the
entry-list validator, the display resolution, the composition inventory, the
entry-list YAML writer, the mount machinery, the revision lifecycle, the durable
`agent-preset/selected' projection, and the blank-session selection are
unchanged.  The `cordis:defservice agent-presets-service (agent-preset-registry
cordis:service)' tail becomes AGENT-PRESETS-SERVICE, a plain subclass of the
DEFINE-SERVICE registry; the registration context, the row's configuration, the
session-projection registry, and the optional agent registry are constructor
arguments, so no body resolves the registry's own neighbours through
`cordis:context-get'.  ACTIVATE registers the `agentPreset' projection and the
`session/event' announcement, keeping every disposer; DEACTIVATE runs them in
reverse.

The legacy package is the bridged anchor for the transition.  The service key,
the shared wire vocabulary, the refusal family, the registry state accessors, and
the revision/definition/mount/audit structures are imported and re-exported, so
the key a consumer resolves, the event a subscriber names, the condition a handler
catches, and every value crossing the boundary are the same objects under both
spellings.  Every registry operation is a generic function with a forwarding
method for the legacy class the tree still mounts, and the native class's slots
are named with the legacy accessors, so both directions operate on one state.
The bridge goes away with the legacy package.

No `cordis:service' is inherited: the adapter provides the instance under the
consumer-visible key, and a framework service would be activated a second time by
that provide.  `typert' Remote and the invariant companion are not ported
throughout this repository, so the source's remote decorators and invariant spec
have no counterpart.

The components load in the order PACKAGE, TYPES, DEFINITION, SESSION, PRESET,
DISPLAY, COMPOSITION, YAML, MOUNT, REGISTRY, SERVICE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cordis-loader"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.preset.agent-preset-registry")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "definition")
                             (:file "session")
                             (:file "preset")
                             (:file "display")
                             (:file "composition")
                             (:file "yaml")
                             (:file "mount")
                             (:file "registry")
                             (:file "service")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-preset-registry/tests"))))

(defsystem "eikonal.harness.native.agent-preset-registry/tests"
  :description "FiveAM suite for the native agent-preset registry"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "cordis"
               "cordis-loader"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent-preset-registry/tests
                          '#:run-tests)))
