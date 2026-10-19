;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.spill.spill
  (:use #:cl)
  (:export
   ;; the locator
   #:spill-locator
   ;; the owner
   #:spill-owner-session-id
   ;; the producer description
   #:spill-source-kind
   #:spill-source-tool-name
   #:spill-source-call-id
   #:spill-source-label
   #:spill-source-session-id
   ;; one save request
   #:save-text-spill-owner
   #:save-text-spill-source
   #:save-text-spill-suggested-name
   #:save-text-spill-content
   ;; a saved artifact
   #:spill-ref-locator
   #:spill-ref-bytes
   #:spill-ref-retrieval-hint
   ;; the service
   #:spill-store
   #:save-text
   ;; failures
   #:spill-error
   #:spill-error-code
   #:unimplemented-save-text-error
   #:unimplemented-save-text-error-object-class))
