(defsystem "eikonal.harness.core.system-prompt"
  :description "Common Lisp port of the harness system-prompt assembly registry"
  :long-description
  "Port of @deepseek-ai/dsh-system-prompt from TypeScript to Common Lisp.

The registry for ordered system sections, dynamic runtime context, tool schemas,
and prompt variables: scoped and global contributions are merged, ordered, and
rendered into the text a model step receives.

The original is one runtime source file plus an invariant companion.  The
companion belongs to `dsh-invariants', which this port records as not ported, so
what it checked is either enforced where the value is used or recorded in
`log.md'.  `dsh-llm' is a peer dependency upstream but only for types
(`ContextSnapshotSection' and `ToolSchema'), which are plists here, so this
system does not depend on it."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "cl-ppcre"
               "schemastery"
               "eikonal.harness.util.values"
               "eikonal.harness.core.scope")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.system-prompt/tests"))))

(defsystem "eikonal.harness.core.system-prompt/tests"
  :description "FiveAM test suite for the system-prompt registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "cordis"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "system-prompt")
                             (:file "scoped")
                             (:file "tool-order"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.system-prompt/tests '#:run-tests)))
