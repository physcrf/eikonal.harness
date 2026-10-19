;;;; package.lisp --- package definition for the test suite

(defpackage #:eikonal.harness.attachment.attachment/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.attachment.attachment
                #:+attachments-service-name+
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
                #:admit-encoded-images
                #:admit-encoded-file
                #:attachment-error
                #:attachment-error-code
                #:attachment-error-message
                #:is-attachment-error
                #:is-image-admission-error
                #:image-attachment-ref-attachment-id
                #:image-attachment-ref-media-type
                #:image-attachment-ref-bytes
                #:image-attachment-ref-name
                #:save-image-attachment-data
                #:save-image-attachment-media-type
                #:save-image-attachment-name
                #:save-file-attachment-data
                #:save-file-attachment-name
                #:image-attachment-limits-max-images-per-message
                #:image-attachment-limits-max-message-image-bytes
                #:image-attachment-limits-media-types
                #:request-image-dimensions
                #:long-edge-dimensions
                #:projected-dimensions-width
                #:projected-dimensions-height)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
