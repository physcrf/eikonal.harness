;;;; package.lisp --- package definition for the shared turn API
;;;;
;;;; This is the "one turn" vocabulary both profile drivers and a co-resident
;;;; host (an editor, a notebook) use: validate a preset, create or resume one
;;;; agent, run one turn, and read back what it appended.  It is deliberately
;;;; separate from BOOT/MINIMAL and BOOT/STANDARD-DRIVER: the profile trees and
;;;; their configuration have nothing to do with running a turn.
;;;;
;;;; The imports are the small vocabulary the code reads unqualified: the
;;;; message readers a turn's answer is derived from, and the agent operations
;;;; that drive it.  Everything else (the native host, the preset registry, the crypto
;;;; utility) is written package-qualified at the call site.

(defpackage #:eikonal.harness.boot.turn
  (:use #:cl)
  (:import-from #:eikonal.harness.native.config
                #:config-option)
  (:import-from #:eikonal.harness.native.llm
                #:content-block-arguments
                #:content-block-name
                #:content-block-text
                #:content-block-type
                #:create-user-message
                #:message-content
                #:message-is-error
                #:message-role)
  (:import-from #:eikonal.harness.native.session
                #:session-derive-messages)
  (:import-from #:eikonal.harness.native.agent
                #:agent-cancel
                #:agent-followup
                #:agent-session)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+
                #:agent-runner
                #:agent-runner-thread
                #:agent-ticket-done-p
                #:agent-ticket-wait
                #:agent-runner-call
                #:ensure-agent-runner
                #:find-agent-runner)
  (:export
   ;; preset validation
   #:normalize-agent-preset
   #:+agent-preset-keys+
   #:agent-preset-key-p
   ;; one agent's lifetime
   #:create-agent
   #:resume-agent
   ;; one turn and its transcript
   #:run-turn
   ;; the same turn, off the caller's thread
   #:start-turn
   #:turn-job
   #:turn-job-p
   #:turn-job-agent
   #:turn-job-thread
   #:turn-job-wait
   #:turn-job-cancel
   #:turn-job-done-p
   #:turn-metrics
   #:last-turn-checkpoint
   #:last-turn-checkpoint-seq
   #:rollback-to-checkpoint
   #:turn-transcript
   #:session-answer))
