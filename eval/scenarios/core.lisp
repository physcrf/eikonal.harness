;;;; core.lisp --- the first scenario set (RH2.2).
;;;;
;;;; These are the deterministic, no-network cases the scenario runner carries
;;;; today.  Each one asserts the turn's durable facts: status, tool calls,
;;;; result error, answer text, and whether the log is a closed turn.

(in-package #:eikonal.harness.test-support.scenario)

(define-scenario :text-only-turn
  :description "a scripted text answer completes a turn"
  :tags (:deterministic :smoke)
  :tools ()
  :script ((:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 0)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :tool-success-turn
  :description "a tool call runs and its result reaches the model"
  :tags (:deterministic :tools)
  :tools ((:name "greet" :reply "hello"))
  :script ((:tool-call "c1" "greet" ())
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :budget-continuation-runs-another-turn
  :description "a budget-exhausted turn continues when the host permits it"
  :tags (:deterministic :budget)
  :tools ((:name "greet" :reply "hello"))
  :script ((:tool-call "c1" "greet" ())
           (:text "done"))
  :max-steps 1
  :budget-continue-limit 1
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:event-count :turn/start 2)
           (:event-count :turn/end 2)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :tool-failure-is-visible-to-the-model
  :description "a failing tool produces the canonical error result, not a retry"
  :tags (:deterministic :tools)
  :tools ((:name "flaky" :reply "recovered" :fail-times 1
            :error-code "SERVICE_UNAVAILABLE"))
  :script ((:tool-call "c1" "flaky" ())
           (:text "saw the error"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" t)
           (:closed-turn)))

(define-scenario :transient-tool-failure-is-retried
  :description "the retry-transient policy retries a transient tool failure"
  :tags (:deterministic :recovery)
  :tools ((:name "flaky" :reply "recovered" :fail-times 1
            :error-code "TIMEOUT"))
  :script ((:tool-call "c1" "flaky" ())
           (:text "done"))
  :recovery :retry-transient
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :provider-error-closes-the-turn
  :description "a provider failure on the first call still closes the turn"
  :tags (:deterministic :provider)
  :tools ()
  :script ((:error "provider down" "SERVICE_UNAVAILABLE"))
  :expect ((:turn-status :error)
           (:tool-calls 0)
           (:closed-turn)))

(define-scenario :multi-tool-turn
  :description "one answer with two tool calls runs both and reaches the model"
  :tags (:deterministic :tools)
  :tools ((:name "alpha" :reply "a") (:name "beta" :reply "b"))
  :script ((:tool-calls ("c1" "alpha" ()) ("c2" "beta" ()))
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 2)
           (:tool-result-error "c1" nil)
           (:tool-result-error "c2" nil)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :unknown-tool-is-a-result-error
  :description "a call to a tool that is not registered is a tool result error"
  :tags (:deterministic :tools)
  :tools ()
  :script ((:tool-call "c1" "missing" ())
           (:text "saw the error"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" t)
           (:closed-turn)))

(define-scenario :budget-stops-after-one-step
  :description "max-steps 1 runs one step and closes with a budget reason"
  :tags (:deterministic :budget)
  :tools ((:name "greet" :reply "hello"))
  :script ((:tool-call "c1" "greet" ())
           (:text "never reached"))
  :max-steps 1
  :expect ((:turn-status :budget)
           (:tool-calls 1)
           (:closed-turn)))

(define-scenario :approval-unavailable-is-re-asked
  :description "an unavailable approval channel is re-asked by the turn policy"
  :tags (:deterministic :approval)
  :tools ((:name "asked" :reply "ran" :requires-approval t))
  :approval-outcomes (:unavailable :allowed-once)
  :script ((:tool-call "c1" "asked" ())
           (:text "done"))
  :recovery :retry-approval
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:event-count :approval/asked 2)
           (:closed-turn)))

(define-scenario :cancel-inside-a-tool-aborts-the-turn
  :description "a cancel from a running tool body aborts the turn cleanly"
  :tags (:deterministic :cancel)
  :tools ((:name "hang" :cancel t :reply "stopped"))
  :script ((:tool-call "c1" "hang" ()))
  :expect ((:turn-status :aborted)
           (:tool-calls 1)
           (:closed-turn)))

(define-scenario :text-then-tool
  :description "an answer may carry text and a tool call in one assistant message"
  :tags (:deterministic :tools)
  :tools ((:name "greet" :reply "hello"))
  :script ((:tool-call "c1" "greet" () "thinking about it")
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :empty-answer-completes
  :description "a completed turn with no answer text is still a closed turn"
  :tags (:deterministic :smoke)
  :tools ()
  :script ((:text ""))
  :expect ((:turn-status :completed)
           (:tool-calls 0)
           (:event-count :assistant/message 1)
           (:closed-turn)))

(define-scenario :approval-granted-once
  :description "an allowed-once approval runs the tool after one ask"
  :tags (:deterministic :approval)
  :tools ((:name "asked" :reply "ran" :requires-approval t))
  :approval-outcomes (:allowed-once)
  :script ((:tool-call "c1" "asked" ())
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:event-count :approval/asked 1)
           (:closed-turn)))

(define-scenario :approval-rejected-is-a-result-error
  :description "a rejected approval is a tool result error, asked once"
  :tags (:deterministic :approval)
  :tools ((:name "asked" :reply "ran" :requires-approval t))
  :approval-outcomes (:rejected)
  :script ((:tool-call "c1" "asked" ())
           (:text "saw the rejection"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" t)
           (:event-count :approval/asked 1)
           (:closed-turn)))

(define-scenario :retry-budget-is-bounded
  :description "a tool that keeps failing exhausts the retry budget, not the loop"
  :tags (:deterministic :recovery)
  :tools ((:name "flaky" :reply "never" :fail-times 5 :error-code "TIMEOUT"))
  :script ((:tool-call "c1" "flaky" ())
           (:text "saw the error"))
  :recovery :retry-transient
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" t)
           (:closed-turn)))

(define-scenario :token-budget-stops-the-turn
  :description "max-tokens 1 stops after the first step's usage"
  :tags (:deterministic :budget)
  :tools ((:name "greet" :reply "hello"))
  :script ((:tool-call "c1" "greet" ())
           (:text "never reached"))
  :max-tokens 1
  :expect ((:turn-status :budget)
           (:tool-calls 1)
           (:closed-turn)))

(define-scenario :two-tools-across-steps
  :description "two model answers, one tool call each, both execute in order"
  :tags (:deterministic :tools)
  :tools ((:name "alpha" :reply "a") (:name "beta" :reply "b"))
  :script ((:tool-call "c1" "alpha" ())
           (:tool-call "c2" "beta" ())
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 2)
           (:tool-result-error "c1" nil)
           (:tool-result-error "c2" nil)
           (:closed-turn)
           (:answer-contains "done")))

(define-scenario :approval-cancelled-is-a-result-error
  :description "a cancelled approval is a tool result error, asked once"
  :tags (:deterministic :approval)
  :tools ((:name "asked" :reply "ran" :requires-approval t))
  :approval-outcomes (:cancelled)
  :script ((:tool-call "c1" "asked" ())
           (:text "saw the cancellation"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" t)
           (:event-count :approval/asked 1)
           (:closed-turn)))

(define-scenario :fs-write-denied-in-read-only
  :description "read-only policy denies a real write with FS_SANDBOX_DENIED"
  :tags (:deterministic :fs :sandbox)
  :fs (:mode :read-only)
  :tools ()
  :script ((:tool-call "c1" "write" (file_path "x.txt" content "hi"))
           (:text "saw the denial"))
  :expect ((:turn-status :completed)
           (:tool-result-code "c1" "FS_SANDBOX_DENIED")
           (:file-exists "x.txt" nil)
           (:closed-turn)))

(define-scenario :fs-write-allowed-in-workspace-write
  :description "workspace-write policy lets the real write tool create the file"
  :tags (:deterministic :fs :sandbox)
  :fs (:mode :workspace-write)
  :tools ()
  :script ((:tool-call "c1" "write" (file_path "x.txt" content "hi"))
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-result-code "c1" nil)
           (:file-content "x.txt" "hi")
           (:closed-turn)))

(define-scenario :goal-create-turn
  :description "create_goal registers a goal through the real goal tools"
  :tags (:deterministic :goal)
  :goal t
  :tools ()
  :script ((:tool-call "c1" "create_goal"
                       (objective "ship the scenario layer"))
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:tool-result-contains "c1" "ship the scenario layer")
           (:closed-turn)))

(define-scenario :goal-create-then-read
  :description "create_goal followed by get_goal reads the goal it created"
  :tags (:deterministic :goal)
  :goal t
  :tools ()
  :script ((:tool-call "c1" "create_goal"
                       (objective "read back the goal"))
           (:tool-call "c2" "get_goal" ())
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 2)
           (:tool-result-error "c1" nil)
           (:tool-result-error "c2" nil)
           (:tool-result-contains "c2" "read back the goal")
           (:closed-turn)))

(define-scenario :subagent-delegation
  :description "the subagent tool runs a child turn and reports its answer"
  :tags (:deterministic :subagent)
  :subagent t
  :tools ()
  :script ((:tool-call "c1" "subagent"
                       (description "probe" prompt "say hi"))
           (:text "child says hi")
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:tool-result-contains "c1" "child says hi")
           (:closed-turn)))

(define-scenario :sequential-workflow-delegation
  :description "the sequential workflow tool passes one subagent result to the next"
  :tags (:deterministic :subagent :workflow)
  :subagent t
  :tools ()
  :script ((:tool-call "c1" "workflow"
                       (steps #(("prompt" "say hi" "label" "probe"))
                              name "chain"))
           (:text "child says hi")
           (:text "done"))
  :expect ((:turn-status :completed)
           (:tool-calls 1)
           (:tool-result-error "c1" nil)
           (:tool-result-contains "c1" "Step 1 (probe):")
           (:tool-result-contains "c1" "child says hi")
           (:closed-turn)))
