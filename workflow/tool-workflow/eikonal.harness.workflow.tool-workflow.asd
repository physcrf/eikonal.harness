(defsystem "eikonal.harness.workflow.tool-workflow"
  :description "Common Lisp port of the workflow tool's outcome text and status"
  :long-description
  "Port of @deepseek-ai/dsh-tool-workflow: the parent-facing result text with its character cap and
truncation footer, the failure text of a non-completed run, the job outcome a background run maps
to, and the model-facing `workflow' tool itself — its parameter schema, its explicit-ask guidance
section, and its presentation card.

The tool's `script' parameter is the port's `plan': this harness has no JavaScript realm, so the
orchestration crosses the seam as JSON data (see WORKFLOW/WORKFLOW-PTC).  `args' and
`run_in_background' are not offered yet: a plan cannot read an argument, and the plan interpreter
runs synchronously.

Components load in the order PACKAGE, RESULT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.workflow.workflow"
               "eikonal.harness.workflow.workflow-ptc"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt" "uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "result")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.workflow.tool-workflow/tests"))))

(defsystem "eikonal.harness.workflow.tool-workflow/tests"
  :description "FiveAM test suite for the workflow tool's outcomes"
  :depends-on ("eikonal.harness.workflow.tool-workflow" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "main"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.workflow.tool-workflow/tests '#:run-tests)))
