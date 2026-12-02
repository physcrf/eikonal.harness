(defsystem "eikonal.harness.native.tool-fs"
  :description "The model-facing filesystem tool suite as a native service"
  :long-description
  "P3 migration of fs/tool-fs.  The `read', `read_image', `write', `edit', and
`apply_patch' tool definitions, their schemas, argument validation, bounded read
windows, the line-numbered read envelope, the result-time contextual diff, the
observation events, and the guarded-mutation diagnostics are unchanged; the tool
registry, the prompt registry, the filesystem, the working-directory service, the
attachment store, the sandbox-policy resolver, the approval service, and the llm
runtime are constructor-injected instead of resolved from the context, and the
plugin tail becomes a native service whose activate keeps every disposer and whose
deactivate withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, READ-RENDER, DIFF,
READ-TARGET, SANDBOX, READ-IMAGE, READ, WRITE, EDIT, ERROR, PATCH-PLAN,
PATCH-COMMIT, APPLY-PATCH-TOOL, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.fs"
               "eikonal.harness.fs.fs-patch"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.attachment")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-fs/tests"))))

(defsystem "eikonal.harness.native.tool-fs/tests"
  :description "FiveAM test suite for the native model-facing filesystem tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.native.tool-fs"

               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.fs"
               "eikonal.harness.fs.fs-patch"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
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
             (symbol-call '#:eikonal.harness.native.tool-fs/tests '#:run-tests)))
