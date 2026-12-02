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
;;;;
;;;; The Host Remote's consumer key is defined here rather than imported from the
;;;; legacy package: a consumer resolves the service by the symbol it imports,
;;;; the provider and the consumer must share the exact symbol, and the row's
;;;; `:provide' alist maps this module's native key to it.  Keeping the key here
;;;; is also what lets the source system be retired without leaving a dependency
;;;; on the plugin class the migration replaces.

(defpackage #:eikonal.harness.native.command-feedback
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:import-from #:eikonal.harness.native.session
                #:session-append
                #:session-id
                #:session-store-get)
  (:import-from #:eikonal.harness.native.agent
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

   ;; the Host Remote as a native service
   #:session-feedback-service
   #:make-session-feedback-service
   #:session-feedback-service-store
   #:session-feedback-record

   ;; the command as a native service
   #:register-command-feedback
   #:command-feedback-service
   #:make-command-feedback-service
   #:command-feedback-service-context
   #:command-feedback-service-runtime
   #:command-feedback-service-disposers))
