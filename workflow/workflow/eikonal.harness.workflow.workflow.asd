(defsystem "eikonal.harness.workflow.workflow"
  :description "Common Lisp port of the workflow engine's event and run lifecycle"
  :long-description
  "Port of @deepseek-ai/dsh-workflow's lifecycle half: the `workflow/*' events, a listener
whose failure is contained, a run that settles once with a status and text instead of a
rejection, and disposal that stops further events.

Not ported (yet): the engine service binding, the script host, and the tool surface.

Components load in the order PACKAGE, ENGINE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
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
