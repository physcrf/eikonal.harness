(defsystem "eikonal.harness.preset.agent-preset-registry"
  :description "Common Lisp port of the agent-preset registry domain definitions"
  :long-description
  "Port of @deepseek-ai/dsh-agent-preset-registry from TypeScript to Common Lisp.

Agent presets are declarative: a preset is an identity, display fields, and an
ordinary Cordis entry list naming the child plugins that compose an Agent.  This
system owns the domain's client payloads (one row per declared preset, the roster,
one rendered composition document, and the public preset record), its remote error
codes and the durable `agent-preset/selected' event, the entry-list validator that
refuses a malformed composition before anything activates, and the Session
projection that reconstructs the preset a session actually runs from its log.

The registry service, the mount machinery that installs a composition, and the
client display rendering are later slices; the definitions here are the storage
and validation layer they build on.

Components load in the order PACKAGE, TYPES, DEFINITION, SESSION, PRESET, INDEX.
TYPES precedes SESSION because the projection reads the event name declared there;
DEFINITION has no dependency on the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json"
               "eikonal.harness.core.scope"
               "cordis"
               "cordis-loader"
               "schemastery")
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
  :in-order-to ((test-op (test-op "eikonal.harness.preset.agent-preset-registry/tests"))))

(defsystem "eikonal.harness.preset.agent-preset-registry/tests"
  :description "FiveAM test suite for the agent-preset registry definitions port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.preset.agent-preset-registry/tests '#:run-tests)))
