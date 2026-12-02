(defsystem "eikonal.harness.interaction.commands"
  :description "Common Lisp port of the harness human-command registry"
  :long-description
  "Port of @deepseek-ai/dsh-commands from TypeScript to Common Lisp.

The plugin-owned human-command registry shared by interactive UI adapters: a
plugin registers slash commands on the global layer or on one agent's scope, the
registry lists the effective descriptors after scoped shadowing, parses a
submitted line, and executes a resolved command without sending it to the model,
logging the command/run + command/done lifecycle pair around the handler.

`brand.ts' carries only the two phantom identifier constructors, which are
identity functions; `types.ts' has no runtime content; and `invariant.ts' belongs
to `dsh-invariants', which this port records as not ported.  See src/index.lisp
for the deviations, chief among them the unported Typert RPC face and the
synchronous handler contract that replaces the original's promise race."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.attachment.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.interaction.commands/tests"))))

(defsystem "eikonal.harness.interaction.commands/tests"
  :description "FiveAM test suite for the human-command registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.interaction.commands"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.attachment.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "commands")
                             (:file "attachments"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.interaction.commands/tests '#:run-tests)))
