(defsystem "dsh.fs.tool-fs"
  :description "Common Lisp port of the harness filesystem tool suite"
  :long-description
  "Port of @deepseek-ai/dsh-tool-fs from TypeScript to Common Lisp.

The model-facing `read', `read_image', `write', and `edit' tools over the Harness
filesystem seam: schemas, argument validation, bounded read windows, the
line-numbered read envelope, the result-time contextual diff, and the observation
events.  Mutations obey whichever mutation policy and sandbox fence the mounted
plugins supply.  The package owns no concrete provider.

`read_image' is composition-conditional: it registers only while an attachment
store is mounted, so a deployment without one simply has no such tool."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.json"
               "dsh.llm.llm"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.session.working-directory"
               "dsh.fs.fs"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.attachment.attachment")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "read-render")
                             (:file "diff")
                             (:file "read-target")
                             (:file "sandbox")
                             (:file "read-image")
                             (:file "read")
                             (:file "write")
                             (:file "edit")
                             (:file "error")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.fs.tool-fs/tests"))))

(defsystem "dsh.fs.tool-fs/tests"
  :description "FiveAM test suite for the filesystem tool suite port"
  :depends-on ("dsh.fs.tool-fs"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.scope"
               "dsh.fs.fs"
               "dsh.fs.fs-local"
               "dsh.fs.fs-observation-policy"
               "dsh.core.scope"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.attachment.attachment"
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
                             (:file "render")
                             (:file "diff")
                             (:file "error")
                             (:file "tools")
                             (:file "image")
                             (:file "integration"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.fs.tool-fs/tests '#:run-tests)))