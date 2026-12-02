(defsystem "eikonal.harness.native.workflow-ptc"
  :description "The plan-executing workflow engine as a native service"
  :long-description
  "P3 migration of workflow/workflow-ptc: the agent() options bag, the default
label, the child-output text, the two caps, the fatality rule the combinators
branch on, the agent-slot pool, and — in place of the JavaScript VM realm — a
PLAN INTERPRETER that executes the same orchestration expressed as JSON data
(agent, parallel, pipeline, phase, log).

The engine is WORKFLOW-PTC, a plain native subclass of the native workflow seam's
WORKFLOW-ENGINE-BASE (not a `cordis:service').  Its row configuration, subagent
runtime, event emitter, and warning sink are constructor arguments; ACTIVATE
resolves the configuration and keeps the inherited disposer stack, and DEACTIVATE
runs it in reverse.  The composition maps the class's native service name onto
+WORKFLOW-ENGINE-SERVICE-NAME+ through the compat adapter's `:provide' alist.

The interpreter has no confined process and no VM, so a plan cannot run host code
at all — see plan.lisp for the two semantic differences (sequential execution,
item-as-context stages).  Components load in the order PACKAGE, RUNTIME,
COMBINATORS, PLAN, ENGINE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.workflow")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime")
                             (:file "combinators")
                             (:file "plan")
                             (:file "engine"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.workflow-ptc/tests"))))

(defsystem "eikonal.harness.native.workflow-ptc/tests"
  :description "FiveAM test suite for the native plan engine"
  :depends-on ("eikonal.harness.native.workflow-ptc"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "combinators")
                             (:file "engine"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workflow-ptc/tests '#:run-tests)))
