(defsystem "eikonal.harness.fs.tool-str-replace-editor"
  :description "Common Lisp port of the harness str_replace_editor tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-str-replace-editor from TypeScript to Common Lisp.

The model-facing `str_replace_editor' over the Harness filesystem seam: `view'
shows numbered file content or a shallow directory listing, `create' makes a new
file, `str_replace' applies a unique literal replacement, and `insert' adds lines
at a chosen boundary.  Mutations obey the same read-before-edit policy and sandbox
fence as the rest of the fs family, enforced by whichever backend and policy
plugins are mounted."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.home-paths"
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
  :in-order-to ((test-op (test-op "eikonal.harness.fs.tool-str-replace-editor/tests"))))

(defsystem "eikonal.harness.fs.tool-str-replace-editor/tests"
  :description "FiveAM test suite for the str_replace_editor tool port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.fs.tool-str-replace-editor"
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
             (symbol-call '#:eikonal.harness.fs.tool-str-replace-editor/tests '#:run-tests)))
