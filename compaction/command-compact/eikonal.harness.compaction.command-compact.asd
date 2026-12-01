(defsystem "eikonal.harness.compaction.command-compact"
  :description "Common Lisp port of the harness human-facing /compact command"
  :long-description
  "Port of @deepseek-ai/dsh-command-compact from TypeScript to Common Lisp.

The `/compact` human command over the backend-independent compaction seam:
EXECUTE-COMPACT asks the registered engine for one explicit manual compaction,
reports progress with the shadowed count and token accounting, and turns the
seam's expected manual failures into concise human-only results.

The components load in the order PACKAGE, INDEX, which is upstream's own: the
package is one module of one source file.

Four differences from the original: the registration is a plain function on the
command registry's own `defplugin`-less entry point (see REGISTER-COMMAND-COMPACT);
the handler's lifecycle drain has no counterpart, because a Common Lisp handler is
synchronous and nothing can be in flight when the plugin is disposed; `assertNever'
is EIKONAL.HARNESS.UTIL.VALUES's own; and the `abort' read is EIKONAL.HARNESS.UTIL.TIMEOUT's abort-signal
predicate.  The original's `loader-composition.spec.ts' drives the whole cordis
Loader over a written YAML config and an injected module map; that machinery
belongs to `cordis-loader', which this checkout tests at its own level, and the
same assembled command plane is exercised here by mounting the plugin in-context."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.interaction.commands"
               "eikonal.harness.compaction.compaction"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.compaction.command-compact/tests"))))

(defsystem "eikonal.harness.compaction.command-compact/tests"
  :description "FiveAM test suite for the /compact command port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.compaction.command-compact"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.interaction.commands"
               "eikonal.harness.compaction.compaction"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-compact"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.compaction.command-compact/tests '#:run-tests)))
