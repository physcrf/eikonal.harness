;;;; messages-images.lisp --- deterministic Messages image preparation
;;;;
;;;; Port of `protocols/messages/images.ts`.  The Messages protocol can reference
;;;; an uploaded file or carry inline base64, and both are bounded; this file
;;;; decides which representation a request uses and refuses one that still does
;;;; not fit, naming how many more oldest occurrences have to be offloaded.
;;;;
;;;;   request version  see COMMON-TYPES.LISP's attachment seam
;;;;   location         (:message N :image N)
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The request versions are an EQUAL hash table
;;;;     `versions` is a `Map` keyed by attachment id upstream, and an attachment
;;;;     id is a string here, so EQUAL is the key test.
;;;;
;;;;   Preparation is synchronous
;;;;     `attachments.readImageRequest(...)` is awaited upstream and answered by
;;;;     the generic function this port declares; see COMMON-TYPES.LISP.  There is
;;;;     no cancellation to thread through it either.
;;;;
;;;;   The pricing re-export is not kept
;;;;     `export { deepSeekImageRequestPricing as imagePricing }` exists so the
;;;;     Messages module can be imported as a whole.  A Common Lisp package has no
;;;;     module graph, so the adapter calls the pricing function directly.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun %image-bounds (connection representation)
  "The offload budget one REPRESENTATION of a request uses.

A raw representation is bounded by the file-reference limit and a base64 one by
the inline limit, and the two have their own byte quanta."
  (let ((raw (eq representation :raw)))
    (list :representation representation
          :max-bytes (if raw
                         (connection-max-request-files-bytes connection)
                         (connection-max-inline-request-image-bytes connection))
          :max-images (connection-max-images-per-request connection)
          :byte-quantum (if raw
                            (connection-image-offload-byte-quantum connection)
                            (connection-inline-image-offload-byte-quantum connection))
          :count-quantum (connection-image-offload-count-quantum connection))))

(defun %image-refs (blocks)
  "Every image reference BLOCKS holds, at any tool-result depth, in order."
  (let ((refs '()))
    (labels ((walk (content)
               (loop for block across content
                     do (cond ((eq (eikonal.harness.native.llm:content-block-type block) :image)
                               (push (eikonal.harness.native.llm:content-block-attachment block) refs))
                              ((eq (eikonal.harness.native.llm:content-block-type block) :tool-result)
                               (walk (eikonal.harness.native.llm:content-block-content block)))))))
      (walk blocks))
    (nreverse refs)))

(defun %assert-images-fit (messages versions connection representation)
  "Refuse a request whose retained occurrences still exceed one route budget."
  (let ((offload-images
          (eikonal.harness.native.llm:required-image-offload
           messages
           (%image-bounds connection representation)
           (lambda (block)
             (getf (gethash (eikonal.harness.native.llm:attachment-ref-attachment-id
                             (eikonal.harness.native.llm:content-block-attachment block))
                            versions)
                   :bytes)))))
    (when (plusp offload-images)
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek Messages ~(~a~) request images exceed the route budget; ~a more oldest occurrence(s) must be offloaded."
                      representation offload-images)
              eikonal.harness.native.llm:+image-offload-required-code+
              :offload-images offload-images)))))

(defun %image-role-supported-p (role)
  "Whether a message with ROLE may carry images in the Messages protocol.

The API allows images in user content and in tool results.  A native V4 :TOOL
message is the tool-result shape and is serialized into a user turn, so it is
allowed too; system and assistant content may not carry images."
  (or (eq role :user) (eq role :tool)))

(defun messages-prepare-images (history connection model-id attachments access)
  "Normalize retained image references before converting Messages content.

HISTORY is durable history, never mutated; CONNECTION carries the request-local
image budgets, MODEL-ID the target model, ATTACHMENTS the mounted store, and
ACCESS the execution-world path resolver.  Answers two values: the projected
history and the prepared request versions keyed by attachment id.

A history holding no image answers itself unchanged, and the versions table is
empty, which is what keeps a text request free of the attachment service."
  (let ((versions (make-hash-table :test 'equal))
        (messages (eikonal.harness.native.llm:project-offloaded-images
                   history
                   (lambda (ref) (eikonal.harness.native.llm:offloaded-image-text ref (funcall access ref))))))
    (unless (some (lambda (message)
                    (eikonal.harness.native.llm:content-has-image (eikonal.harness.native.llm:message-content message)))
                  messages)
      (return-from messages-prepare-images (values messages versions)))
    (let ((model (find model-id (connection-models connection)
                       :key #'catalog-model-id :test #'equal)))
      (unless (and model (find :image (catalog-model-input-modalities model)) attachments)
        (error (eikonal.harness.native.llm:make-llm-error
                "DeepSeek Messages image input requires a vision model and attachment service"
                "UNSUPPORTED_CONTENT"))))
    (when (some (lambda (message)
                  (and (not (%image-role-supported-p
                             (eikonal.harness.native.llm:message-role message)))
                       (eikonal.harness.native.llm:content-has-image (eikonal.harness.native.llm:message-content message))))
                messages)
      (error (eikonal.harness.native.llm:make-llm-error
              "DeepSeek Messages supports images only in user messages and tool results"
              "UNSUPPORTED_CONTENT")))
    (let ((model (find model-id (connection-models connection)
                       :key #'catalog-model-id :test #'equal)))
      (loop for message across messages
            do (dolist (ref (%image-refs (eikonal.harness.native.llm:message-content message)))
                 (let ((id (eikonal.harness.native.llm:attachment-ref-attachment-id ref)))
                   (unless (gethash id versions)
                     (setf (gethash id versions)
                           (attachment-store-read-image-request
                            attachments ref (resolve-request-image-target model ref))))))))
    (%assert-images-fit messages versions connection :raw)
    (values messages versions)))

(defun messages-inline-images (messages versions connection)
  "Require logged offload before retrying images that exceed the inline budget.

Answers MESSAGES unchanged when it is within both the inline byte bound and the
image-count bound."
  (%assert-images-fit messages versions connection :base64)
  messages)

(defun messages-prepare-file-ids (messages versions files)
  "Resolve retained images to Files ids, recording every occurrence.

FILES is the request-owned Files resolution and recovery state.  The answer is a
table from durable attachment identity to the provider id, which is what the
serializer reads to choose a file reference over inline bytes."
  (let ((ids (make-hash-table :test 'equal)))
    (loop for message across messages
          for index from 1
          do (let ((image 0))
               (dolist (ref (%image-refs (eikonal.harness.native.llm:message-content message)))
                 (incf image)
                 (setf (gethash (eikonal.harness.native.llm:attachment-ref-attachment-id ref) ids)
                       (request-files-resolve files
                                              (gethash (eikonal.harness.native.llm:attachment-ref-attachment-id ref)
                                                       versions)
                                              (list :message index :image image))))))
    ids))
