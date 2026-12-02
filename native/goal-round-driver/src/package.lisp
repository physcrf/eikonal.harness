;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `index.ts' carries the lifecycle driver and `prompt.ts' the
;;;; model-visible continuation prompt it injects.  A Common Lisp package has no
;;;; subpath exports, so both are published from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the agent registry and its live agents and dispatcher, the session
;;;; log's readers and its durability checkpoint, the goal domain's service
;;;; methods, the llm seam's message builders and readers, and the value walk the
;;;; queued-record comparison uses.
;;;;
;;;; The Cordis import is the logger's writer, not the composition: the service
;;;; takes its logger and its listener capability as constructor arguments, so no
;;;; body resolves a service out of the surrounding context.

(defpackage #:eikonal.harness.native.goal-round-driver
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:logger-warn)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-cancel
                #:agent-followup
                #:agent-id
                #:agent-inbox
                #:agent-registry-current-initiator
                #:agent-registry-get
                #:agent-registry-list
                #:agent-registry-without-initiator
                #:agent-session
                #:agent-status
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-prepend)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:event-data
                #:event-type
                #:session-id
                #:session-store-flush
                #:turn-end-event-reason
                #:event-message)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:goal-service-block
                #:goal-service-disarm
                #:goal-service-get
                #:goal-service-pause)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-content
                #:message-id
                #:message-source)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export
   ;; the model-visible continuation prompt
   #:render-goal-round-prompt

   ;; the native service: its constructor, its injected dependencies, and the
   ;; disposers ACTIVATE retains
   #:goal-round-driver-service #:make-goal-round-driver-service
   #:goal-round-driver-service-agents #:goal-round-driver-service-goals
   #:goal-round-driver-service-sessions #:goal-round-driver-service-on
   #:goal-round-driver-service-logger #:goal-round-driver-service-configuration
   #:goal-round-driver-service-disposers))
