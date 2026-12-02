;;;; package.lisp --- the native human-command registry
;;;;
;;;; The native port's own package.  The native service protocol is USEd
;;;; because this module defines one service whose ACTIVATE and DEACTIVATE are
;;;; specializations.  The service-name constant and every shape the module
;;;; publishes are defined and exported here, so a consumer names this package.
;;;;
;;;; Six neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module consumes the
;;;; session log, the live agent, the scope chain, the attachment seam, and two
;;;; utilities, and `use' would adopt the whole of each.  CORDIS stays qualified
;;;; at the notify site, as the sibling native packages keep it, because the
;;;; event bus is still the host's.

(defpackage #:eikonal.harness.native.commands
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.session
                #:session-append)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.scope
                #:make-named-entries
                #:named-entries-insert
                #:make-scoped-layers
                #:scoped-layers-merge
                #:scoped-layers-effect)
  (:import-from #:eikonal.harness.attachment.attachment
                #:admit-encoded-images
                #:attachment-error
                #:attachment-error-message)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   ;; the service name
   #:+commands-service-name+

   ;; the two identity constructors of `brand.ts'
   #:command-definition-id
   #:command-id

   ;; the parser
   #:parse-command

   ;; the native service and its members
   #:command-runtime-service
   #:make-command-runtime-service
   #:command-runtime-service-context
   #:command-runtime-service-attachments
   #:command-runtime-service-warn
   #:command-runtime-service-layers
   #:command-runtime-service-command-seq
   #:command-runtime-service-instance-token
   #:command-runtime-service-file-receipt-resolver
   #:command-runtime-service-disposers
   #:command-runtime-register
   #:command-runtime-register-file-receipt-resolver
   #:command-runtime-find
   #:command-runtime-list
   #:command-runtime-execute

   ;; failures
   #:commands-error
   #:commands-error-code
   #:invalid-command-definition-error
   #:invalid-command-result-error
   #:command-already-registered-error
   #:command-receipt-resolver-error
   #:command-aborted-error))
