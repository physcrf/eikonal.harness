;;;; attachment-bridge.lisp --- the local store answers the provider's image seam.
;;;;
;;;; The provider (llm-deepseek) must not depend on the attachment package, and
;;;; the attachment package must not depend on the provider, so each declares its
;;;; own generic.  This driver composes both and is the one layer entitled to
;;;; bridge them: without this method the provider's default signals
;;;; ATTACHMENT-STORE-READ-ERROR for a perfectly serviceable local store.

(in-package #:eikonal.harness.boot.standard-driver)

(defmethod eikonal.harness.native.llm-deepseek:attachment-store-read-image-request
    ((store eikonal.harness.native.attachment-local:local-attachment-store)
     ref target)
  "Read REF at TARGET through the local store's own request-image operation."
  (eikonal.harness.native.attachment:attachment-store-read-image-request
   store ref target))
