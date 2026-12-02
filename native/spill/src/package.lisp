;;;; package.lisp --- package definition for the native spill seam
;;;;
;;;; The package is the native port's own, and the native service protocol is
;;;; USEd because SPILL-STORE is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; Every name in the seam is now authored here: +SPILL-STORE-SERVICE-NAME+,
;;;; SPILL-ERROR and its code, UNIMPLEMENTED-SAVE-TEXT-ERROR, the vocabulary
;;;; readers, and the SAVE-TEXT generic.  The retired
;;;; EIKONAL.HARNESS.SPILL.SPILL package is no longer a dependency, so there is
;;;; one spelling of the key a consumer resolves, the condition a backend
;;;; signals, and the accessors every caller reads.
;;;;
;;;; The key a consumer resolves the service by is +SPILL-STORE-SERVICE-NAME+,
;;;; whose value is this package's own SPILL-STORE symbol -- the same symbol that
;;;; names the class.  A symbol can name a class and a value at once, and reusing
;;;; it keeps the source's shape in which the class itself was the key.  The
;;;; compat adapter maps a backend's native service name onto this exact object.

(defpackage #:eikonal.harness.native.spill
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the service key
   #:+spill-store-service-name+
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
   ;; the native service and its constructor arguments
   #:spill-store
   #:make-spill-store
   #:spill-store-disposers
   #:save-text
   ;; failures
   #:spill-error
   #:spill-error-code
   #:unimplemented-save-text-error
   #:unimplemented-save-text-error-object-class))
