;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose two
;;;; source files are `index.ts' (the producer, the Remote service, and the
;;;; command) and `types.ts' (type-only vocabulary with no runtime content).  A
;;;; Common Lisp package has no type-only module, so the shapes `types.ts'
;;;; declares live in the docstrings of the functions that carry them and
;;;; everything the module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the command registry's service name, identity constructor, and
;;;; registration call; the session's log append, id reader, and the store
;;;; lookup the Remote resolves a session through; the anonymous identity the
;;;; acknowledgement reports; and the JSON model's empty-object sentinel, which
;;;; is what a submission carrying neither text nor category records.

(defpackage #:eikonal.harness.feedback.command-feedback
  (:use #:cl)
  (:import-from #:eikonal.harness.interaction.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:session-append
                #:session-id
                #:session-store-get)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.identity.anonymous-user-id
                #:get-or-create-anonymous-user-id)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export
   ;; the module's own names
   #:+command-feedback-name+
   #:+command-feedback-inject+
   #:+feedback-categories+
   #:+feedback-usage+
   #:+session-feedback-service-name+

   ;; the command-independent producer and the human command
   #:record-feedback
   #:execute-feedback-command

   ;; the Host Remote and the plugin entry point
   #:session-feedback-record
   #:session-feedback-service
   #:register-command-feedback
   #:command-feedback))
