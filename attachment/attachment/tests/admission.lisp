;;;; admission.lisp --- the wire-form admission cases
;;;;
;;;; Port of `tests/admission.spec.ts'.  The original's delegation doubles are
;;;; plain objects whose `saveImages' is a mock; here each is a real subclass of
;;;; ATTACHMENT-STORE that records the batch it was handed, which is the same
;;;; contract with the language's own tool for it.

(in-package #:eikonal.harness.attachment.attachment/tests)

(in-suite attachment-suite)

;;; ---------------------------------------------------------------------------
;;; Delegation doubles
;;; ---------------------------------------------------------------------------

(defclass delegating-store (attachment-store)
  ((batches :initform '() :accessor delegating-store-batches)
   (refused :initform nil :accessor delegating-store-refused))
  (:documentation
   "A store that records each batch it is handed and answers ordered references."))

(defmethod attachment-store-save-images ((store delegating-store) inputs)
  (push inputs (delegating-store-batches store))
  (when (delegating-store-refused store)
    (error (delegating-store-refused store)))
  (let ((index 0))
    (map 'vector
         (lambda (input)
           (incf index)
           (let ((ref (list :attachment-id (format nil "att-~d" index)
                            :media-type (save-image-attachment-media-type input)
                            :bytes (length (save-image-attachment-data input))
                            :width 1 :height 1)))
             (if (plist-key-present-p input :name)
                 (append ref (list :name (save-image-attachment-name input)))
                 ref)))
         inputs)))

(defclass delegating-file-store (attachment-store)
  ((file-input :initform nil :accessor delegating-file-store-file-input))
  (:documentation
   "A store that records the exact file input it is handed and answers a fixed ref."))

(defmethod attachment-store-save-file ((store delegating-file-store) input)
  (setf (delegating-file-store-file-input store) input)
  (list :attachment-id "file-1"
        :name (or (save-file-attachment-name input) "file")
        :bytes (length (save-file-attachment-data input))))

;;; ---------------------------------------------------------------------------
;;; admit-encoded-images
;;; ---------------------------------------------------------------------------

(test decodes-every-member-and-delegates-one-ordered-batch
  (let* ((store (make-instance 'delegating-store :ctx (cordis:make-context)))
         (refs (admit-encoded-images
                store
                (vector (list :media-type "image/png" :data "AAAA" :name "first.png")
                        (list :media-type "image/jpeg" :data "AAAA" :name "second.jpg")))))
    (is (= 1 (length (delegating-store-batches store))))
    (let ((batch (first (delegating-store-batches store))))
      (is (equalp (list (list "first.png" "image/png" 3)
                        (list "second.jpg" "image/jpeg" 3))
                  (map 'list (lambda (input)
                               (list (save-image-attachment-name input)
                                     (save-image-attachment-media-type input)
                                     (length (save-image-attachment-data input))))
                       batch))))
    (is (equal '("att-1" "att-2")
               (map 'list #'image-attachment-ref-attachment-id refs)))))

(test omits-the-name-from-store-inputs-when-the-upload-has-none
  (let* ((store (make-instance 'delegating-store :ctx (cordis:make-context)))
         (refs (admit-encoded-images
                store
                (vector (list :media-type "image/webp" :data "AAAA")))))
    (let ((batch (first (delegating-store-batches store))))
      (is (not (plist-key-present-p (aref batch 0) :name))))
    (is (null (image-attachment-ref-name (aref refs 0))))))

(test delegates-an-empty-batch-unchanged
  (let* ((store (make-instance 'delegating-store :ctx (cordis:make-context)))
         (refs (admit-encoded-images store (vector))))
    (is (zerop (length refs)))
    (is (= 1 (length (delegating-store-batches store))))
    (is (zerop (length (first (delegating-store-batches store)))))))

(test rejects-non-canonical-and-empty-base64-before-any-store-call
  (let ((store (make-instance 'delegating-store :ctx (cordis:make-context))))
    (dolist (data '("" "AAA" "!!!!"))
      (let ((condition (signalled-condition
                        (lambda ()
                          (admit-encoded-images
                           store
                           (vector (list :media-type "image/png" :data data)))))))
        (is (eql :invalid-image-base64 (attachment-error-code condition)))))
    (is (null (delegating-store-batches store)))))

(test propagates-the-store-batch-rejection-unchanged
  (let* ((store (make-instance 'delegating-store :ctx (cordis:make-context)))
         (refused (make-condition 'attachment-error
                                  :message "Image batch exceeds the configured image-count limit."
                                  :code :too-many-images)))
    (setf (delegating-store-refused store) refused)
    (let ((condition (signalled-condition
                      (lambda ()
                        (admit-encoded-images
                         store
                         (vector (list :media-type "image/png" :data "AAAA")))))))
      (is (eq refused condition)))))

;;; ---------------------------------------------------------------------------
;;; admit-encoded-file
;;; ---------------------------------------------------------------------------

(test decodes-canonical-base64-and-delegates-verbatim-commit
  (let* ((store (make-instance 'delegating-file-store :ctx (cordis:make-context)))
         (ref (admit-encoded-file store (list :data "AAAA" :name "blob.bin"))))
    (is (equalp (list :data (octets 0 0 0) :name "blob.bin")
                (delegating-file-store-file-input store)))
    (is (equal "blob.bin" (getf ref :name)))
    (is (eql 3 (getf ref :bytes)))))

(test accepts-an-empty-payload-as-a-zero-byte-file-and-omits-an-absent-name
  (let* ((store (make-instance 'delegating-file-store :ctx (cordis:make-context)))
         (ref (admit-encoded-file store (list :data ""))))
    (is (not (plist-key-present-p (delegating-file-store-file-input store) :name)))
    (is (eql 0 (getf ref :bytes)))))

(test rejects-non-canonical-base64-without-touching-the-store
  (let ((store (make-instance 'delegating-file-store :ctx (cordis:make-context))))
    (let ((condition (signalled-condition
                      (lambda () (admit-encoded-file store (list :data "not base64!!"))))))
      (is (eql :invalid-file-base64 (attachment-error-code condition))))
    (is (null (delegating-file-store-file-input store)))))

;;; ---------------------------------------------------------------------------
;;; AttachmentStore.admitPromptContent
;;; ---------------------------------------------------------------------------

(defclass no-image-store (attachment-store)
  ()
  (:documentation
   "A store whose image path must never be reached by a prompt without uploads."))

(defmethod attachment-store-save-images ((store no-image-store) inputs)
  (declare (ignore store inputs))
  (error "prompts without image uploads must not reach the store"))

(test passes-through-text-and-durable-files-without-touching-image-storage
  (let* ((store (make-instance 'no-image-store :ctx (cordis:make-context)))
         (result (attachment-store-admit-prompt-content
                  store
                  (vector (list :type :text :text "hello")
                          (list :type :file :attachment +admission-file-ref+)))))
    (is (equalp (vector (list :type :text :text "hello")
                        (list :type :file :attachment +admission-file-ref+))
                result))))

(test replaces-images-and-passes-through-files-in-part-order
  (let* ((store (make-instance 'delegating-store :ctx (cordis:make-context)))
         (result (attachment-store-admit-prompt-content
                  store
                  (vector (list :type :image :media-type "image/png" :data "AQ==")
                          (list :type :file :attachment +admission-file-ref+)
                          (list :type :text :text "between")
                          (list :type :image :media-type "image/png" :data "Ag==")))))
    (is (equalp
         (vector (list :type :image
                       :attachment (list :attachment-id "att-1" :media-type "image/png"
                                         :bytes 1 :width 1 :height 1))
                 (list :type :file :attachment +admission-file-ref+)
                 (list :type :text :text "between")
                 (list :type :image
                       :attachment (list :attachment-id "att-2" :media-type "image/png"
                                         :bytes 1 :width 1 :height 1)))
         result))))
