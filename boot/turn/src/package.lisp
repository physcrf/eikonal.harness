;;;; package.lisp --- package definition for the shared turn API
;;;;
;;;; This is the "one turn" vocabulary both profile drivers and a co-resident
;;;; host (an editor, a notebook) use: validate a preset, create or resume one
;;;; agent, run one turn, and read back what it appended.  It is deliberately
;;;; separate from BOOT/MINIMAL and BOOT/MINIMAL-DRIVER: the minimal profile's
;;;; tree and configuration have nothing to do with running a turn, and the
;;;; socket-and-terminal entry has nothing to do with either.
;;;;
;;;; The imports are the small vocabulary the code reads unqualified: the
;;;; message readers a turn's answer is derived from, and the agent operations
;;;; that drive it.  Everything else (the native host, the preset registry, the crypto
;;;; utility) is written package-qualified at the call site.

(defpackage #:eikonal.harness.boot.turn
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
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
                #:agent-followup
                #:agent-session)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+)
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
   #:turn-transcript
   #:session-answer))
