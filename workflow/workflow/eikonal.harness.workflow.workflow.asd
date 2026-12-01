(defsystem "eikonal.harness.workflow.workflow"
  :description "Common Lisp port of the workflow engine's event and run lifecycle"
  :long-description
  "Port of @deepseek-ai/dsh-workflow: the seam's vocabulary and lifecycle — the `workflow/*'
events, a listener whose failure is contained, a run that settles once with a status and text
instead of a rejection, and disposal that stops further events — plus the identity block, the
typed failure every engine shares, and the abstract engine class an implementation subclasses.

The engine implementation lives in WORKFLOW/WORKFLOW-PTC (the plan interpreter) and the
model-facing surface in WORKFLOW/TOOL-WORKFLOW.

Components load in the order PACKAGE, TYPES, ENGINE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "cl-ppcre" "cordis"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "engine"))))
  :in-order-to ((test-op (test-op "eikonal.harness.workflow.workflow/tests"))))

(defsystem "eikonal.harness.workflow.workflow/tests"
  :description "FiveAM test suite for the workflow engine lifecycle"
  :depends-on ("eikonal.harness.workflow.workflow" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.workflow.workflow/tests '#:run-tests)))
