(defsystem "eikonal.harness.native.permission-presets"
  :description "The user-facing permission presets as a native service"
  :long-description
  "P3 migration of interaction/permission-presets.  The preset fold, the durable
`permission/preset' intent, the two canonical knob setters, the `permissions'
session projection, the process-level catalog, the Auto integration hook, and the
`/permission' command are unchanged; the Cordis DEFSERVICE tail becomes a plain
DEFINE-SERVICE class whose shell, approval, sessions, projection registry,
settings provider, command registry, registration context, and configuration are
constructor arguments, so no body resolves a service through
`cordis:context-get'.  ACTIVATE registers the settings section, the projection,
the `agent/created' listener, and the command, keeping every disposer;
DEACTIVATE runs them in reverse.

This system owns the whole vocabulary the module publishes: the service key and
the module constants, the PRESET-SPEC class and its readers, the eight protocol
generics, the configuration schema, and the refusal family.  The two knob
vocabularies and their write paths are imported from the native seams that own
them (NATIVE.SANDBOX-POLICY and NATIVE.USER-APPROVAL).  No legacy package remains
as an anchor.

`invariant.ts' installs a `dsh-invariants' check this repository does not carry,
and `client.ts' is type-only, so neither is ported.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.commands")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.permission-presets/tests"))))

(defsystem "eikonal.harness.native.permission-presets/tests"
  :description "FiveAM test suite for the native permission presets service"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.service"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.compat"
               "cordis"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.permission-presets/tests
                          '#:run-tests)))
