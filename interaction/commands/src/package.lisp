;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `types.ts' declares only interfaces and whose `invariant.ts' companion
;;;; belongs to `dsh-invariants', which this port does not provide.  `brand.ts'
;;;; carries the two phantom identifier constructors, which are identity here.
;;;;
;;;; Six neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module consumes the session log,
;;;; the live agent, the scope chain, the attachment seam, and two utilities, and
;;;; `use' would adopt the whole of each.  CORDIS is qualified at each site, as
;;;; the sibling interaction packages qualify it, so the framework's shadowed
;;;; `provide' never reaches this namespace.

(defpackage #:eikonal.harness.interaction.commands
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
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
                #:+attachments-service-name+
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

   ;; the service and its members
   #:command-runtime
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
