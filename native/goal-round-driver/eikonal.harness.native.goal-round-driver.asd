(defsystem "eikonal.harness.native.goal-round-driver"
  :description "The same-session goal-round lifecycle driver as a native service"
  :long-description
  "P3 migration of goal/goal-round-driver.  The scheduling, the race fences, and
the model-visible continuation prompt are unchanged; the agent registry, the goal
service, the session store, the listener capability, and the logger are injected,
and the listeners plus the teardown are the service instance's retained
disposers."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.goal")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "prompt")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.goal-round-driver/tests"))))

(defsystem "eikonal.harness.native.goal-round-driver/tests"
  :description "FiveAM suite for the native goal-round driver service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.goal-round-driver"

               "eikonal.harness.test-support.goal-testkit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "goal-round-driver"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.goal-round-driver/tests '#:run-tests)))
