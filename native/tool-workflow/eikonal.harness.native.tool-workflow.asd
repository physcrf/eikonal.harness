(defsystem "eikonal.harness.native.tool-workflow"
  :description "The model-facing workflow tool as a native service"
  :long-description
  "P3 migration of workflow/tool-workflow.  The parent-facing result text with its
character cap and truncation footer, the failure text of a non-completed run, the
job outcome a background run maps to, and the model-facing `workflow' tool itself
— its parameter schema, its explicit-ask guidance section, and its presentation
card — are unchanged; the tool registry, the prompt registry, and the workflow
engine are constructor-injected instead of resolved from the context, and the
plugin tail becomes a native service whose activate keeps every disposer and whose
deactivate withdraws them in reverse.

The tool's `script' parameter is the port's `plan': this harness has no JavaScript
realm, so the orchestration crosses the seam as JSON data (see
WORKFLOW/WORKFLOW-PTC).  `args' and `run_in_background' are not offered yet: a plan
cannot read an argument, and the plan interpreter runs synchronously.

The components load in the order PACKAGE, RESULT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "result")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-workflow/tests"))))

(defsystem "eikonal.harness.native.tool-workflow/tests"
  :description "FiveAM suite for the native workflow tool"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-workflow"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.workflow-ptc"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "main"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-workflow/tests '#:run-tests)))
