(defsystem "eikonal.harness.test-support.scenario"
  :description "Executable scenarios: deterministic end-to-end turns without a network"
  :long-description
  "RH2.2's scenario layer.  A scenario is data: a scripted model, a small set of
tools, budgets, and assertions about the turn that results.  DEFINE-SCENARIO
registers one; RUN-SCENARIOS builds a fresh in-process tree per scenario, drives
RUN-TURN, and checks the assertions against the durable session events.  Nothing
here calls a provider or the network, and the same scenario runs twice with the
same answer."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.boot.turn"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.workspace"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.host"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.goal"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "scenario")))))
