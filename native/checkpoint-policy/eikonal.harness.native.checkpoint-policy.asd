(defsystem "eikonal.harness.native.checkpoint-policy"
  :description "Semantic durability checkpoints as a native service"
  :long-description
  "P3 migration of session/session-checkpoint-policy.  The three boundaries, the
fail-closed order, and the retry-checkpoint/skip-checkpoint restarts are unchanged;
the store and the listener capability arrive as constructor arguments, and the
services the ported plugin injected become the row's :inject declaration."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.checkpoint-policy/tests"))))

(defsystem "eikonal.harness.native.checkpoint-policy/tests"
  :description "FiveAM suite for the native checkpoint policy"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.native.checkpoint-policy"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.checkpoint-policy/tests '#:run-tests)))
