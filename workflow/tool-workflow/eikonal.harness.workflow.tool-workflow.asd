(defsystem "eikonal.harness.workflow.tool-workflow"
  :description "Common Lisp port of the workflow tool's outcome text and status"
  :long-description
  "Port of @deepseek-ai/dsh-tool-workflow's outcome half: the parent-facing result text with its
character cap and truncation footer, the failure text of a non-completed run, and the job outcome a
background run maps to.

Not ported (yet): the tool definition, the background job starter, the event recorder, and the
progress mirrors.

Components load in the order PACKAGE, RESULT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "result"))))
  :in-order-to ((test-op (test-op "eikonal.harness.workflow.tool-workflow/tests"))))

(defsystem "eikonal.harness.workflow.tool-workflow/tests"
  :description "FiveAM test suite for the workflow tool's outcomes"
  :depends-on ("eikonal.harness.workflow.tool-workflow" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.workflow.tool-workflow/tests '#:run-tests)))
