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

Everything the retired legacy package published is authored here: the service
key, the shared wire vocabulary, the refusal family, the registry state
accessors, and the revision/definition/mount/audit structures.  Every registry
operation is a generic function over this class.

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
               ;; The tree a preset's rows mount into is the native host's; the
               ;; Cordis entry tree stays only for a Cordis caller.
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json")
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
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent"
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
