(defsystem "eikonal.harness.fs.tool-fs"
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
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.session.working-directory"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-patch"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.attachment.attachment")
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
                             (:file "patch-plan")
                             (:file "patch-commit")
                             (:file "apply-patch-tool")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.tool-fs/tests"))))

(defsystem "eikonal.harness.fs.tool-fs/tests"
  :description "FiveAM test suite for the filesystem tool suite port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.tool-executor" "eikonal.harness.fs.tool-fs"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-patch"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.native.compat"
               "eikonal.harness.core.scope"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.attachment.attachment"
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
                             (:file "patch-plan")
                             (:file "render")
                             (:file "diff")
                             (:file "error")
                             (:file "tools")
                             (:file "image")
                             (:file "integration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.tool-fs/tests '#:run-tests)))
