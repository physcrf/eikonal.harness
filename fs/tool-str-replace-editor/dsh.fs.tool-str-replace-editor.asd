(defsystem "dsh.fs.tool-str-replace-editor"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.json"
               "dsh.util.home-paths"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.fs.fs"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.fs.tool-str-replace-editor/tests"))))

(defsystem "dsh.fs.tool-str-replace-editor/tests"
  :description "FiveAM test suite for the str_replace_editor tool port"
  :depends-on ("dsh.fs.tool-str-replace-editor"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.scope"
               "dsh.fs.fs"
               "dsh.fs.fs-local"
               "dsh.fs.fs-observation-policy"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.session.session-projection"
               "dsh.llm.llm"
               "dsh.util.json"
               "dsh.util.timeout"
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
             (symbol-call '#:dsh.fs.tool-str-replace-editor/tests '#:run-tests)))