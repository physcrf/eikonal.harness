(defsystem "eikonal.harness.session.tool-working-directory"
  :description "Common Lisp port of the harness working_directory tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-working-directory from TypeScript to Common Lisp.

The model-facing `working_directory' tool over the `workingDirectory' service.  A
call without `cd' answers the current directory after validating it; a call with
`cd' changes the Session's directory and answers the canonical result.  The
tool declares one optional string parameter and a closed output object holding the
absolute `cwd'.

The tool authors no validation of its own beyond the declared schema: path
existence, relative resolution, and the agent requirement all belong to the service
the plugin injects."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "schemastery" "eikonal.harness.core.tools"
               "eikonal.harness.session.working-directory"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.tool-working-directory/tests"))))

(defsystem "eikonal.harness.session.tool-working-directory/tests"
  :description "FiveAM test suite for the working_directory tool's Common Lisp port"
  :depends-on ("eikonal.harness.session.tool-working-directory"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.tool-working-directory/tests '#:run-tests)))
