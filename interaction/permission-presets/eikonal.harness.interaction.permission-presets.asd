(defsystem "eikonal.harness.interaction.permission-presets"
  :description "Common Lisp port of the harness user-facing permission presets"
  :long-description
  "Port of @deepseek-ai/dsh-permission-presets from TypeScript to Common Lisp.

User-facing permission presets over the independent sandbox-mode and
approval-policy knobs.  A switch records the selected preset as durable, log-only
user intent and then writes the changed knobs through their canonical setters;
execution, prompt narration, and replay keep reading their own knob folds, so the
preset event preserves user intent when two presets share a bundle.  The read side
is a process-level catalog plus the `permissions` session projection (the effective
current value only); the write side is the `/permission` command.

See src/index.lisp for the deviations, chief among them the Typert Remote face
being replaced by an ordinary method, a preset bundle being a plist, and the
catalog notification dispatching in parallel mode so every listener runs and its
failures are aggregated.

The components load in upstream's own order PACKAGE, ERRORS, INDEX.  `types.ts' and
`client.ts' are type-only outlets with no runtime content, so what they declare
lives in the docstrings of the functions that carry it; `invariant.ts' installs a
`dsh-invariants' check this repository does not carry, and is not ported."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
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
  :in-order-to ((test-op (test-op "eikonal.harness.interaction.permission-presets/tests"))))

(defsystem "eikonal.harness.interaction.permission-presets/tests"
  :description "FiveAM test suite for the permission-presets port"
  :depends-on ("eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.interaction.permission-presets"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.commands"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.interaction.permission-presets/tests '#:run-tests)))
