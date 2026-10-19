;;;; service.lisp --- the store's contract
;;;;
;;;; Port of `tests/index.spec.ts'.  The original's store doubles subclass
;;;; ATTACHMENT-STORE and record the calls they reach; here they do the same.
;;;;
;;;; One deviation is recorded in ERRORS.LISP's header and repeated at the two
;;;; classifier cases below: the original's `isAttachmentError' and
;;;; `isImageAdmissionError' also accept a structurally compatible failure from
;;;; another package installation, matched by its `code'.  A Common Lisp
;;;; condition's class is its identity, so those arms have no counterpart and are
;;;; not asserted.

(in-package #:eikonal.harness.attachment.attachment/tests)

(in-suite attachment-suite)

;;; ---------------------------------------------------------------------------
;;; The recording store
;;; ---------------------------------------------------------------------------

(defclass recording-store (attachment-store)
  ((calls :initform '() :accessor recording-store-calls-raw)
   (reject-validation-at :initform nil :accessor recording-store-reject-validation-at)
   (reject-save-at :initform nil :accessor recording-store-reject-save-at))
  (:documentation
   "A store that records the member calls it reaches and can refuse one of each."))

(defun recording-store-calls (store)
  "STORE's recorded member calls, in the order they happened."
  (reverse (recording-store-calls-raw store)))

(defun %recorded-byte (input)
  "The first byte of INPUT's data, or zero, as the original's `data[0] ?? 0'."
  (let ((data (save-image-attachment-data input)))
    (if (plusp (length data)) (aref data 0) 0)))

(defmethod attachment-store-image-limits ((store recording-store))
  +limits+)

(defmethod attachment-store-validate-image ((store recording-store) input)
  (let ((value (%recorded-byte input)))
    (push (format nil "validate:~d" value) (recording-store-calls-raw store))
    (when (eql value (recording-store-reject-validation-at store))
      (error "invalid:~d" value))))

(defmethod attachment-store-save-image ((store recording-store) input)
  (let* ((data (save-image-attachment-data input))
         (value (%recorded-byte input)))
    (push (format nil "save:~d" value) (recording-store-calls-raw store))
    (when (eql value (recording-store-reject-save-at store))
      (error "write:~d" value))
    (let ((ref (list :attachment-id (format nil "sha256:~64,'0d" value)
                     :media-type (save-image-attachment-media-type input)
                     :bytes (length data)
                     :width 1
                     :height 1)))
      (if (plist-key-present-p input :name)
          (append ref (list :name (save-image-attachment-name input)))
          ref))))

(defmethod attachment-store-read-image ((store recording-store) ref &optional signal)
  (declare (ignore store ref signal))
  (error "not used"))

(defmethod attachment-store-read-image-request ((store recording-store) ref target
                                                &optional signal)
  (declare (ignore target signal))
  (push (format nil "request:~a" (image-attachment-ref-name ref))
        (recording-store-calls-raw store))
  (list :variant-id (format nil "sha256:~64,'0d" (image-attachment-ref-bytes ref))
        :attachment ref
        :data (octets (image-attachment-ref-bytes ref))
        :media-type (image-attachment-ref-media-type ref)
        :bytes 1
        :width (getf ref :width)
        :height (getf ref :height)
        :depth :uchar
        :space :srgb
        :has-alpha nil))

(defclass unsupported-projection-store (attachment-store)
  ()
  (:documentation
   "A store that implements validation and saving but no request projection."))

(defmethod attachment-store-image-limits ((store unsupported-projection-store))
  +limits+)

(defmethod attachment-store-validate-image ((store unsupported-projection-store) input)
  (declare (ignore store input))
  nil)

(defmethod attachment-store-save-image ((store unsupported-projection-store) input)
  (declare (ignore store input))
  (error "not used"))

(defmethod attachment-store-read-image ((store unsupported-projection-store) ref
                                        &optional signal)
  (declare (ignore store ref signal))
  (error "not used"))

(defclass recording-file-store (recording-store)
  ((file-input :initform nil :accessor recording-file-store-file-input))
  (:documentation
   "A recording store that also stores verbatim files and records the input."))

(defmethod attachment-store-save-file ((store recording-file-store) input)
  (setf (recording-file-store-file-input store) input)
  (list :attachment-id (concatenate 'string "sha256:" (repeat-string "cd" 32))
        :name (or (save-file-attachment-name input) "unnamed")
        :bytes (length (save-file-attachment-data input))))

;;; ---------------------------------------------------------------------------
;;; saveImages
;;; ---------------------------------------------------------------------------

(test validates-the-complete-batch-before-saving-in-input-order
  (let* ((store (make-instance 'recording-store :ctx (cordis:make-context)))
         (refs (attachment-store-save-images store (vector (image 1) (image 2)))))
    (is (equal '("validate:1" "validate:2" "save:1" "save:2")
               (recording-store-calls store)))
    (is (equal '("1.png" "2.png")
               (map 'list #'image-attachment-ref-name refs)))))

(test rejects-count-aggregate-bytes-and-deployment-media-types-before-validation
  (let ((store (make-instance 'recording-store :ctx (cordis:make-context))))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-images
                         store (vector (image 1) (image 2) (image 3)))))))
      (is (eql :too-many-images (attachment-error-code condition))))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-images
                         store
                         (vector (list :data (octets 1 2 3) :media-type "image/png")
                                 (list :data (octets 4 5 6) :media-type "image/png")))))))
      (is (eql :images-too-large (attachment-error-code condition))))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-images
                         store (vector (image 1 "image/jpeg")))))))
      (is (eql :unsupported-image-type (attachment-error-code condition))))
    (is (null (recording-store-calls store)))))

(test starts-no-writes-when-any-member-fails-validation
  (let ((store (make-instance 'recording-store :ctx (cordis:make-context))))
    (setf (recording-store-reject-validation-at store) 2)
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-images store (vector (image 1) (image 2)))))))
      (is (not (null (search "invalid:2" (princ-to-string condition))))))
    (is (equal '("validate:1" "validate:2") (recording-store-calls store)))))

(test returns-no-partial-references-when-storage-fails-after-an-earlier-commit
  (let ((store (make-instance 'recording-store :ctx (cordis:make-context))))
    (setf (recording-store-reject-save-at store) 2)
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-images store (vector (image 1) (image 2)))))))
      (is (not (null (search "write:2" (princ-to-string condition))))))
    (is (equal '("validate:1" "validate:2" "save:1" "save:2")
               (recording-store-calls store)))))

;;; ---------------------------------------------------------------------------
;;; readImageRequest
;;; ---------------------------------------------------------------------------

(test reports-unsupported-request-projection-while-preserving-cancellation
  (let* ((store (make-instance 'unsupported-projection-store :ctx (cordis:make-context)))
         (ref (attachment-store-save-image
               (make-instance 'recording-store :ctx (cordis:make-context))
               (image 1))))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-read-image-request
                         store ref (list :width 1 :height 1 :max-bytes 1))))))
      (is (eql :attachment-projection-unsupported (attachment-error-code condition))))
    (let* ((signal (make-abort-signal))
           (reason (make-condition 'simple-error
                                   :format-control "cancel unsupported projection"
                                   :format-arguments nil)))
      (abort-signal-abort signal reason)
      (let ((condition (signalled-condition
                        (lambda ()
                          (attachment-store-read-image-request
                           store ref (list :width 1 :height 1 :max-bytes 1)
                           signal)))))
        (is (eq reason condition))))))

(test rejects-generic-file-storage-and-exposes-no-provider-owned-host-path
  (let* ((store (make-instance 'recording-store :ctx (cordis:make-context)))
         (ref (attachment-store-save-image store (image 1))))
    (is (null (attachment-store-image-host-path store ref)))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-file
                         store (list :data (octets 1) :name "notes.txt"))))))
      (is (eql :attachment-files-unsupported (attachment-error-code condition))))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attachment-store-save-file-stream
                         store (list :data nil :name "notes.txt"))))))
      (is (eql :attachment-files-unsupported (attachment-error-code condition))))
    (is (null (attachment-store-file-host-path store +file-ref+)))
    (let ((condition (signalled-condition
                      (lambda () (attachment-store-read-file-stream store +file-ref+)))))
      (is (eql :attachment-files-unsupported (attachment-error-code condition))))
    (let* ((signal (make-abort-signal))
           (reason (make-condition 'simple-error
                                   :format-control "cancel unsupported file read"
                                   :format-arguments nil)))
      (abort-signal-abort signal reason)
      (let ((condition (signalled-condition
                        (lambda ()
                          (attachment-store-read-file-stream store +file-ref+ signal)))))
        (is (eq reason condition))))))

;;; ---------------------------------------------------------------------------
;;; file admission
;;; ---------------------------------------------------------------------------

(test decodes-encoded-files-through-the-service-and-exposes-attachment-errors
  (let ((store (make-instance 'recording-file-store :ctx (cordis:make-context))))
    (let ((ref (attachment-store-admit-encoded-file
                store (list :data "AQID" :name "notes.bin"))))
      (is (equal "notes.bin" (getf ref :name)))
      (is (eql 3 (getf ref :bytes))))
    (is (equalp (list :data (octets 1 2 3) :name "notes.bin")
                (recording-file-store-file-input store)))
    (is (attachment-store-is-attachment-error
         store
         (make-condition 'attachment-error :message "disk failed"
                                           :code :attachment-write-failed)))
    (is (not (attachment-store-is-attachment-error
              store
              (make-condition 'simple-error :format-control "unknown failure"
                                             :format-arguments nil))))))

;;; ---------------------------------------------------------------------------
;;; Failure classification
;;; ---------------------------------------------------------------------------

(test is-image-admission-error-separates-caller-correctable-failures-from-storage-faults
  (is (is-image-admission-error
       (make-condition 'attachment-error :message "bad bytes" :code :invalid-image)))
  (is (is-image-admission-error
       (make-condition 'attachment-error :message "bad base64" :code :invalid-image-base64)))
  (is (is-image-admission-error
       (make-condition 'attachment-error :message "too many" :code :too-many-images)))
  ;; A foreign Error carrying an image code is accepted by the original; see the
  ;; file header for why that arm has no counterpart.
  (is (not (is-image-admission-error
            (make-condition 'attachment-error :message "corrupt object"
                                              :code :attachment-corrupt))))
  (is (not (is-image-admission-error
            (make-condition 'attachment-error :message "disk failed"
                                              :code :attachment-write-failed))))
  (is (not (is-image-admission-error
            (make-condition 'simple-error :format-control "unknown failure"
                                           :format-arguments nil)))))

(test is-attachment-error-recognizes-attachment-failures-by-class
  (is (is-attachment-error
       (make-condition 'attachment-error :message "bad base64"
                                         :code :invalid-file-base64)))
  ;; The foreign-with-code and non-error-object arms have no counterpart; see the
  ;; file header.
  (is (not (is-attachment-error
            (make-condition 'simple-error :format-control "unknown failure"
                                           :format-arguments nil)))))
