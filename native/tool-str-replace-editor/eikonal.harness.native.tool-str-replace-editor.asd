(defsystem "eikonal.harness.native.tool-str-replace-editor"
  :description "The model-facing str_replace_editor tool as a native service"
  :long-description
  "P3 migration of fs/tool-str-replace-editor.  The `str_replace_editor' tool
definition, its schema, argument validation, `view', `create', `str_replace', and
`insert' bodies, the numbered file view, the shallow directory listing, the
result-time clipping, the read-before-edit and sandbox fences, and the call
presentation are unchanged; the tool registry, the filesystem, and the optional
sandbox-policy resolver are constructor-injected instead of resolved from the
context, and the plugin tail becomes a native service whose activate keeps every
disposer and whose deactivate withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.agent"
               "eikonal.harness.fs.fs"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-str-replace-editor/tests"))))

(defsystem "eikonal.harness.native.tool-str-replace-editor/tests"
  :description "FiveAM test suite for the native str_replace_editor tool"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.tool-str-replace-editor"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.native.compat"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cordis"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-str-replace-editor/tests
                          '#:run-tests)))
