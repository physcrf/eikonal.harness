(defsystem "eikonal.harness.native.agent-preset-registry"
  :description "The declared agent-preset registry as a native service"
  :long-description
  "Port of preset/agent-preset-registry.  The client payloads, the
entry-list validator, the display resolution, the composition inventory, the
entry-list YAML writer, the mount machinery, the revision lifecycle, the durable
`agent-preset/selected' projection, and the blank-session selection are
unchanged.  The `defservice agent-presets-service' tail becomes AGENT-PRESETS-SERVICE, a plain subclass of the
DEFINE-SERVICE registry; the registration context, the row's configuration, the
session-projection registry, and the optional agent registry are constructor
arguments, so no body resolves the registry's own neighbours through
a context lookup.  ACTIVATE registers the `agentPreset' projection and the
`session/event' announcement, keeping every disposer; DEACTIVATE runs them in
reverse.

Everything the retired legacy package published is authored here: the service
key, the shared wire vocabulary, the refusal family, the registry state
accessors, and the revision/definition/mount/audit structures.  Every registry
operation is a generic function over this class.

No a framework service is inherited: the composition provides the instance under the
consumer-visible key, and a framework service would be activated a second time by
that provide.  `typert' Remote and the invariant companion are not ported
throughout this repository, so the source's remote decorators and invariant spec
have no counterpart.

The components load in the order PACKAGE, TYPES, DEFINITION, SESSION, PRESET,
DISPLAY, COMPOSITION, YAML, MOUNT, REGISTRY, SERVICE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"


               ;; The tree a preset's rows mount into is the native host's.
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.native.settings"
               "eikonal.harness.util.values"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.fs")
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
                             (:file "index")
                             (:file "preset-integration-package")
                             (:file "preset-integration-errors")
                             (:file "preset-integration-index")
                             (:file "default-model-package")
                             (:file "default-model-index")
                             (:file "instructions-package")
                             (:file "instructions-errors")
                             (:file "instructions-digest")
                             (:file "instructions-config")
                             (:file "instructions-render")
                             (:file "instructions-files")
                             (:file "instructions-state")
                             (:file "instructions-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-preset-registry/tests"))))

(defsystem "eikonal.harness.native.agent-preset-registry/tests"
  :description "FiveAM suite for the native agent-preset registry"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.agent-preset-registry"

               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "sb-posix"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"


               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "preset-integration-test-package")
                             (:file "preset-integration-test-suite")
                             (:file "default-model-test-package")
                             (:file "default-model-test-suite")
                             (:file "default-model-test-cases")
                             (:file "instructions-test-package")
                             (:file "instructions-test-suite")
                             (:file "instructions-test-config")
                             (:file "instructions-test-render")
                             (:file "instructions-test-discovery")
                             (:file "instructions-test-state")
                             (:file "instructions-test-injection")
                             (:file "instructions-test-nested")
                             (:file "instructions-test-sync"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent-preset-registry/tests
                          '#:run-tests)))
