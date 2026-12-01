(defsystem "eikonal.harness.workflow.workflow-ptc"
  :description "Common Lisp port of the workflow script runtime's decisions"
  :long-description
  "Port of @deepseek-ai/dsh-workflow-ptc as this port can honestly carry it: the agent() options
bag, the default label, the child-output text, the two caps, the fatality rule the combinators
branch on — and, in place of the JavaScript VM realm, a PLAN INTERPRETER that executes the same
orchestration expressed as JSON data (agent, parallel, pipeline, phase, log).

The interpreter is the mountable engine: the plugin `workflow-ptc' provides the seam's
`workflow-engine' service, starts children through `subagent', and answers a settled run.  It has
no confined process and no VM, so a plan cannot run host code at all — see plan.lisp for the
reasoning and the two semantic differences (sequential execution, item-as-context stages).

Components load in the order PACKAGE, RUNTIME, COMBINATORS, PLAN, ENGINE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "cl-ppcre" "cordis" "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.jobs"
               "eikonal.harness.subagent.subagent"
               "eikonal.harness.workflow.workflow")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime")
                             (:file "combinators")
                             (:file "plan")
                             (:file "engine"))))
  :in-order-to ((test-op (test-op "eikonal.harness.workflow.workflow-ptc/tests"))))

(defsystem "eikonal.harness.workflow.workflow-ptc/tests"
  :description "FiveAM test suite for the workflow runtime decisions"
  :depends-on ("eikonal.harness.workflow.workflow-ptc" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "combinators")
                             (:file "engine"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.workflow.workflow-ptc/tests '#:run-tests)))
