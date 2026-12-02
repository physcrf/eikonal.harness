;;;; package.lisp --- package definition
;;;;
;;;; The native home of the attachment storage seam, and the retirement of the
;;;; legacy package.  One package for the module, because upstream is one npm
;;;; package with six source files: `brand.ts' carries the two phantom identifier
;;;; constructors, `error.ts' the failure class and its code sets, `types.ts' the
;;;; durable and wire vocabulary, `admission.ts' the base64 wire admission,
;;;; `request-projection.ts' the pure request-image geometry, and `index.ts' the
;;;; service.  `index.ts' re-exports the others, so the module is one namespace.
;;;;
;;;; The service protocol (DEFINE-SERVICE, ACTIVATE, DEACTIVATE) is USEd because
;;;; this module defines the seam's abstract service and its lifecycle.  Every
;;;; protocol name, shape reader, condition, and the service-name constant is
;;;; authored here: the retired EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT package is no
;;;; longer a dependency, so a consumer imports the one spelling this package
;;;; exports and the tree's `:provide' alist maps it.
;;;;
;;;; The two identity constructors of `brand.ts' are not here.  See TYPES.LISP's
;;;; header: `AttachmentId()` and `ImageVariantId()` are each `return value as T',
;;;; so a branded attachment id is a string and there is nothing to port.
;;;;
;;;; Names follow the file that owns them: a durable or wire shape reader is
;;;; IMAGE-ATTACHMENT-REF-*, FILE-ATTACHMENT-REF-*, and so on, the projected
;;;; geometry is PROJECTED-DIMENSIONS-*, and the service's members are
;;;; ATTACHMENT-STORE-*.

(defpackage #:eikonal.harness.native.attachment
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the service name, a string rather than a symbol
   #:+attachments-service-name+

   ;; the abstract native service, its constructor, and its disposer list
   #:attachment-store
   #:make-attachment-store
   #:attachment-store-disposers

   ;; the durable reference to one immutable normalized image
   #:image-attachment-ref-attachment-id
   #:image-attachment-ref-media-type
   #:image-attachment-ref-bytes
   #:image-attachment-ref-width
   #:image-attachment-ref-height
   #:image-attachment-ref-name
   #:image-attachment-ref-original-dimensions

   ;; the durable reference to one verbatim stored file
   #:file-attachment-ref-attachment-id
   #:file-attachment-ref-name
   #:file-attachment-ref-bytes

   ;; a base64-encoded wire upload
   #:encoded-file-attachment-data
   #:encoded-file-attachment-name
   #:encoded-image-attachment-media-type
   #:encoded-image-attachment-data
   #:encoded-image-attachment-name

   ;; a commit request
   #:save-file-attachment-data
   #:save-file-attachment-name
   #:save-file-stream-attachment-data
   #:save-file-stream-attachment-signal
   #:save-file-stream-attachment-name
   #:save-image-attachment-data
   #:save-image-attachment-media-type
   #:save-image-attachment-name

   ;; what a store answers for a stored image
   #:stored-image-attachment-ref
   #:stored-image-attachment-data

   ;; deployment limits and the request-image target
   #:image-attachment-limits-max-image-bytes
   #:image-attachment-limits-max-images-per-message
   #:image-attachment-limits-max-message-image-bytes
   #:image-attachment-limits-max-image-pixels
   #:image-attachment-limits-max-image-dimension
   #:image-attachment-limits-media-types
   #:image-request-target-width
   #:image-request-target-height
   #:image-request-target-max-bytes

   ;; one derived request image
   #:request-image-attachment-variant-id
   #:request-image-attachment-attachment
   #:request-image-attachment-data
   #:request-image-attachment-media-type
   #:request-image-attachment-bytes
   #:request-image-attachment-width
   #:request-image-attachment-height
   #:request-image-attachment-depth
   #:request-image-attachment-space
   #:request-image-attachment-has-alpha

   ;; prompt content, before and after admission
   #:prompt-content-part-type
   #:prompt-content-part-text
   #:prompt-content-part-media-type
   #:prompt-content-part-data
   #:prompt-content-part-name
   #:attachment-admission-part-type
   #:attachment-admission-part-text
   #:attachment-admission-part-attachment
   #:attachment-admission-part-media-type
   #:attachment-admission-part-data
   #:attachment-admission-part-name
   #:admitted-prompt-content-part-type
   #:admitted-prompt-content-part-text
   #:admitted-prompt-content-part-attachment

   ;; the projected request-image geometry
   #:projected-dimensions-width
   #:projected-dimensions-height
   #:request-image-dimensions
   #:long-edge-dimensions

   ;; the failure class and its closed code sets
   #:attachment-error
   #:attachment-error-code
   #:attachment-error-message
   #:+image-admission-error-codes+
   #:+attachment-error-codes+
   #:is-attachment-error
   #:is-image-admission-error

   ;; the service and its members
   #:attachment-store
   #:attachment-store-image-limits
   #:attachment-store-validate-image
   #:attachment-store-validate-image-batch
   #:attachment-store-save-images
   #:attachment-store-save-image
   #:attachment-store-read-image
   #:attachment-store-image-host-path
   #:attachment-store-admit-prompt-content
   #:attachment-store-admit-encoded-file
   #:attachment-store-is-attachment-error
   #:attachment-store-save-file
   #:attachment-store-save-file-stream
   #:attachment-store-read-file-stream
   #:attachment-store-file-host-path
   #:attachment-store-read-image-request

   ;; the wire-form base64 admission
   #:admit-encoded-images
   #:admit-encoded-file

   ;; the refusals this module authors itself
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
