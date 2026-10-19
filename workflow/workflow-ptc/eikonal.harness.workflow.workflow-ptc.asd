(defsystem "eikonal.harness.workflow.workflow-ptc"
  :description "Common Lisp port of the workflow script runtime's decisions"
  :long-description
  "Port of @deepseek-ai/dsh-workflow-ptc's provider-independent half: the agent() options bag,
the default label, the child-output text, the two caps, and the fatality rule the combinators
branch on.

Not ported (yet): the confined process, the VM realm, the progress batching, and the engine
service.

Components load in the order PACKAGE, RUNTIME, COMBINATORS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime")
                             (:file "combinators"))))
  :in-order-to ((test-op (test-op "eikonal.harness.workflow.workflow-ptc/tests"))))

(defsystem "eikonal.harness.workflow.workflow-ptc/tests"
  :description "FiveAM test suite for the workflow runtime decisions"
  :depends-on ("eikonal.harness.workflow.workflow-ptc" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "combinators"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.workflow.workflow-ptc/tests '#:run-tests)))
