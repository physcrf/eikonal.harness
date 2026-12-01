;;;; content.lisp --- content projection, image pricing, file handles

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +image-id+ (concatenate 'string "sha256:" (make-string 64 :initial-element #\a))
  "An image attachment identifier, the shape a digest has.")

(defparameter +file-id+
  (with-output-to-string (out) (dotimes (index 32) (write-string "ab" out)))
  "A file attachment identifier whose digest prefix is the eight digits `abababab`.")

(defparameter +source+ (list :kind :plugin :plugin "test"))

(defun image-block (bytes &optional offloaded)
  "An :IMAGE block of BYTES, marked offloaded when OFFLOADED is true."
  (let ((block (list :type :image
                     :attachment (list :attachment-id +image-id+
                                       :media-type "image/png"
                                       :bytes bytes
                                       :width 1
                                       :height 1))))
    (if offloaded (append block (list :offloaded t)) block)))

(defun file-block (name &optional (bytes 42))
  "A :FILE block named NAME holding BYTES bytes."
  (list :type :file
        :attachment (list :attachment-id (concatenate 'string "sha256:" +file-id+)
                          :name name
                          :bytes bytes)))

(defun user-message (&rest blocks)
  "A user message over BLOCKS, detached the way every message is."
  (create-user-message (coerce blocks 'vector) +source+))

(defun bytes-of (block)
  "The attachment byte count BLOCK reports, which is what an image price reads."
  (attachment-ref-bytes (content-block-attachment block)))

(defun omitted-placeholder (ref)
  "The placeholder the original's tests use."
  (declare (ignore ref))
  "[omitted]")

(defun request-of (lengths &optional offloaded)
  "One user message holding an image of each length in LENGTHS.

OFFLOADED names the positions to mark as already offloaded."
  (vector (create-user-message
           (coerce (loop for bytes in lengths
                         for index from 0
                         collect (image-block bytes (and (member index offloaded) t)))
                   'vector)
           +source+)))

;;; ---------------------------------------------------------------------------
;;; The image walk
;;; ---------------------------------------------------------------------------

(test required-image-offload-visits-every-depth-in-message-order
  (let ((seen '())
        (content (vector
                  (text-block "before")
                  (image-block 1)
                  (list :type :tool-result :tool-call-id "shot"
                        :content (vector
                                  (text-block "x")
                                  (image-block 2)
                                  (list :type :tool-result :tool-call-id "nested"
                                        :content (vector
                                                  (list :type :tool-result
                                                        :tool-call-id "deep"
                                                        :content (vector (image-block 4)))))))
                  (image-block 3))))
    (is (= 4 (required-image-offload
              (vector (create-user-message content +source+))
              (list :representation :raw :max-images 0)
              (lambda (block)
                (push (bytes-of block) seen)
                (bytes-of block)))))
    (is (same '(1 2 4 3) (nreverse seen)))))

;;; ---------------------------------------------------------------------------
;;; Offloaded images
;;; ---------------------------------------------------------------------------

(test project-offloaded-images-keeps-untouched-messages-by-identity
  (let* ((messages (vector (user-message (image-block 300))))
         (projected (project-offloaded-images messages #'omitted-placeholder)))
    (is (eq (aref messages 0) (aref projected 0)))))

(test project-offloaded-images-replaces-marked-occurrences
  (let* ((messages (vector
                    (user-message (list :type :tool-result :tool-call-id "shot"
                                        :content (vector (image-block 3 t))))
                    (user-message (image-block 3 t) (image-block 3))))
         (projected (project-offloaded-images
                     messages
                     (lambda (ref) (format nil "[omitted]:~a" (attachment-ref-bytes ref))))))
    (is (same (vector (text-block "[omitted]:3"))
               (content-block-content (aref (message-content (aref projected 0)) 0))))
    (let ((content (message-content (aref projected 1))))
      (is (same (text-block "[omitted]:3") (aref content 0)))
      (is (same (image-block 3) (aref content 1))))
    ;; the durable message keeps its mark: projection returns shallow copies
    (is (same (image-block 3 t) (aref (message-content (aref messages 1)) 0)))))

(test project-offloaded-images-keeps-unchanged-nested-content
  (let* ((nested (list :type :tool-result :tool-call-id "text-only"
                       :content (vector (text-block "kept"))))
         (messages (vector (user-message nested (image-block 3 t))))
         (projected (project-offloaded-images messages #'omitted-placeholder)))
    (is (same (vector nested (text-block "[omitted]"))
               (message-content (aref projected 0))))))

;;; ---------------------------------------------------------------------------
;;; The request-image budget
;;; ---------------------------------------------------------------------------

(test required-image-offload-removes-whole-quanta-past-the-budget
  (let ((raw (list :representation :raw)))
    (is (= 0 (required-image-offload (request-of '(4 4 4 4)) raw #'bytes-of)))
    (is (= 0 (required-image-offload (request-of '(4 4 4 4))
                                     (append raw (list :max-bytes 16)) #'bytes-of)))
    (is (= 0 (required-image-offload (request-of '(4 4 4 4))
                                     (append raw (list :max-images 4)) #'bytes-of)))
    ;; One excess image rounds up to the whole count quantum.
    (is (= 2 (required-image-offload (request-of '(4 4 4 4 4))
                                     (append raw (list :max-images 4 :count-quantum 2))
                                     #'bytes-of)))
    ;; One excess byte removes a whole byte quantum, crossing the second image.
    (is (= 2 (required-image-offload (request-of '(4 4 4 4 1))
                                     (append raw (list :max-bytes 16 :byte-quantum 5))
                                     #'bytes-of)))
    ;; 129 one-mebibyte images under a 128 MiB bound with a 64 MiB quantum
    ;; offload the oldest 65.
    (let ((mib (* 1024 1024)))
      (is (= 65 (required-image-offload
                 (request-of (make-list 129 :initial-element mib))
                 (append raw (list :max-bytes (* 128 mib) :byte-quantum (* 64 mib)))
                 #'bytes-of))))))

(test required-image-offload-skips-offloaded-and-prices-base64
  (let ((base64 (list :representation :base64 :max-bytes 8)))
    (is (= 1 (required-image-offload (request-of '(3 3 3)) base64 #'bytes-of)))
    (is (= 0 (required-image-offload (request-of '(3 3 3) '(0)) base64 #'bytes-of)))))

;;; ---------------------------------------------------------------------------
;;; Model-facing image access
;;; ---------------------------------------------------------------------------

(test request-image-handle-text-describes-preview-path-and-uncertainty
  (let* ((id (concatenate 'string "sha256:" (make-string 64 :initial-element #\b)))
         (attachment (list :attachment-id id
                           :media-type "image/png"
                           :bytes 4000
                           :width 2048
                           :height 1536
                           :name "source \"map\".png"))
         (version (list :width 923 :height 692)))
    ;; Without a resolved path the model is told the source may differ and given
    ;; no local copy to read.
    (is (string= (format nil "Image \"source \\\"map\\\".png\" (~a); request preview 923x692px. It may be resized or re-encoded; source dimensions, format, and byte size may differ."
                         id)
                 (request-image-handle-text attachment version)))
    (is (string= (format nil "Image \"source \\\"map\\\".png\" (~a); request preview 923x692px. Normalized copy (read-only; may be resized or re-encoded): \"/tmp/.dsh/attachments/v1/objects/bb/object\" (2048x1536px, image/png). Source dimensions, format, and byte size may differ. Copy to a writable path ending in .png before editing."
                         id)
                 (request-image-handle-text
                  attachment
                  version
                  (list :readonly-path "/tmp/.dsh/attachments/v1/objects/bb/object"))))))

(test resolve-image-attachment-access-bridges-only-through-the-mapping
  (let ((attachment (content-block-attachment (image-block 1)))
        (host-of (lambda (ref) (declare (ignore ref)) "/host/.dsh/attachments/object")))
    (is (same (list :readonly-path "/workspace/.attachments/object")
               (resolve-image-attachment-access
                host-of
                (lambda (host) (if (string= host "/host/.dsh/attachments/object")
                                   "/workspace/.attachments/object"
                                   nil))
                attachment)))
    (is (null (resolve-image-attachment-access host-of (lambda (host) (declare (ignore host)) nil)
                                               attachment)))
    (is (null (resolve-image-attachment-access
               (lambda (ref) (declare (ignore ref)) nil)
               (lambda (host) host)
               attachment)))))

(test request-image-handle-text-names-each-occurrence-from-its-own-reference
  ;; Request versions are prepared per attachment id, so one shared version may
  ;; serve occurrences whose display names differ.
  (let* ((id (concatenate 'string "sha256:" (make-string 64 :initial-element #\b)))
         (version (list :width 8 :height 8)))
    (dolist (name '("first.png" "second.png"))
      (let ((attachment (list :attachment-id id :media-type "image/png" :bytes 4000
                              :width 8 :height 8 :name name)))
        (is (search (format nil "~s" name)
                    (request-image-handle-text attachment version)))))))

(test offloaded-image-text-keeps-a-useful-identity-with-and-without-a-path
  (let* ((id (concatenate 'string "sha256:" (make-string 64 :initial-element #\d)))
         (ref (list :attachment-id id :media-type "image/jpeg" :bytes 10
                    :width 10 :height 5 :name "photo.jpg")))
    (is (search "No local normalized image path is available" (offloaded-image-text ref)))
    (is (string= (format nil "[image omitted to fit request image limits; \"photo.jpg\" (~a). Normalized copy (read-only; may be resized or re-encoded): \"/tmp/object\" (10x5px, image/jpeg). Source dimensions, format, and byte size may differ. Copy to a writable path ending in .jpg before editing.]"
                         id)
                 (offloaded-image-text ref (list :readonly-path "/tmp/object"))))))

(test offloaded-image-text-names-the-writable-extension
  (dolist (pair '(("image/png" ".png")
                  ("image/jpeg" ".jpg")
                  ("image/webp" ".webp")
                  ("image/gif" ".gif")))
    (let ((ref (list :attachment-id +image-id+ :media-type (first pair)
                     :bytes 1 :width 1 :height 1)))
      (is (search (format nil "writable path ending in ~a" (second pair))
                  (offloaded-image-text ref (list :readonly-path "/tmp/object")))))))

(test offloaded-image-text-rejects-a-media-type-outside-the-union
  (let* ((ref (list :attachment-id +image-id+ :media-type "image/tiff"
                    :bytes 1 :width 1 :height 1))
         (text (error-text (lambda ()
                             (offloaded-image-text ref (list :readonly-path "/tmp/object"))))))
    (is (search "unreachable variant in image extension" text))))

;;; ---------------------------------------------------------------------------
;;; Text-only projection
;;; ---------------------------------------------------------------------------

(test project-images-for-text-model-returns-image-free-history-unchanged
  (let ((plain (vector (user-message (text-block "plain")))))
    (is (eq plain (project-images-for-text-model plain)))
    (let ((nested (vector (user-message
                           (list :type :tool-result :tool-call-id "plain-result"
                                 :content (message-content (aref plain 0)))))))
      (is (eq nested (project-images-for-text-model nested))))))

(test project-images-for-text-model-replaces-direct-and-nested-images
  (let* ((placeholder (text-only-image-text
                       (content-block-attachment (image-block 3))))
         (plain (user-message (text-block "plain")))
         (nested (list :type :tool-result :tool-call-id "nested-image"
                       :content (vector (text-block "before") (image-block 3)
                                        (text-block "after"))))
         (unchanged (list :type :tool-result :tool-call-id "text-only"
                          :content (vector (text-block "unchanged"))))
         (visual (user-message (text-block "lead") (image-block 3) unchanged nested))
         (projected (project-images-for-text-model (vector plain visual))))
    (is (eq plain (aref projected 0)))
    (let ((content (message-content (aref projected 1))))
      (is (same (text-block "lead") (aref content 0)))
      (is (same placeholder (content-block-text (aref content 1))))
      (is (same unchanged (aref content 2)))
      (let ((inner (content-block-content (aref content 3))))
        (is (same (text-block "before") (aref inner 0)))
        (is (same placeholder (content-block-text (aref inner 1))))
        (is (same (text-block "after") (aref inner 2)))))))

;;; ---------------------------------------------------------------------------
;;; File projection
;;; ---------------------------------------------------------------------------

(test content-has-file-detects-top-level-and-nested-blocks
  (is (not (content-has-file (vector (text-block "x")))))
  (is (content-has-file (vector (file-block "a.txt"))))
  (is (content-has-file
       (vector (list :type :tool-result :tool-call-id "call-1"
                     :content (vector (list :type :tool-result :tool-call-id "call-2"
                                            :content (vector (file-block "deep.txt")))))))))

(test content-has-file-reads-current-content-on-every-call
  ;; The scan retains no results, so a caller that mutates a nested block between
  ;; two calls observes the change.
  (let* ((nested (make-array 1 :adjustable t :fill-pointer 1
                             :initial-contents (list (text-block "plain"))))
         (content (vector (list :type :tool-result :tool-call-id "nested"
                                :content nested))))
    (is (not (content-has-file content)))
    (vector-push-extend (file-block "later.txt") nested)
    (is (content-has-file content))
    (vector-pop nested)
    (is (not (content-has-file content)))))

(test file-handle-text-renders-the-path-or-the-no-path-fallback
  (let ((ref (content-block-attachment (file-block "notes.pdf"))))
    (let ((with-path (file-handle-text ref "/home/.dsh/attachments/v1/files/ab/x/notes.pdf")))
      (is (search "\"notes.pdf\"" with-path))
      (is (search "42 bytes" with-path))
      (is (search "sha256:abababab" with-path))
      (is (search "\"/home/.dsh/attachments/v1/files/ab/x/notes.pdf\"" with-path))
      (is (search "include this saved path in the delegation prompt" with-path))
      (is (search "only subagents sharing this execution environment can read it" with-path)))
    (let ((without-path (file-handle-text ref nil)))
      (is (search "current execution environment cannot access a readable path" without-path))
      (is (search "do not claim to have read it" without-path)))))

(test project-files-to-text-replaces-every-occurrence
  (let* ((plain (user-message (text-block "hi")))
         (unchanged (list :type :tool-result :tool-call-id "call-plain"
                          :content (vector (text-block "unchanged result"))))
         (messages (vector plain
                           (user-message
                            (file-block "top.csv")
                            (text-block "keep")
                            unchanged
                            (list :type :tool-result :tool-call-id "call-3"
                                  :content (vector (file-block "nested.csv"))))))
         (projected (project-files-to-text
                     messages
                     (lambda (ref) (format nil "/copies/~a" (attachment-ref-name ref))))))
    (is (not (eq messages projected)))
    (is (eq (aref messages 0) (aref projected 0)))
    (let* ((durable (message-content (aref messages 1)))
           (content (message-content (aref projected 1))))
      (is (same (text-block (file-handle-text (content-block-attachment (file-block "top.csv"))
                                               "/copies/top.csv"))
                 (aref content 0)))
      (is (same (text-block "keep") (aref content 1)))
      (is (eq (aref durable 2) (aref content 2)))
      (is (same (text-block (file-handle-text
                              (content-block-attachment (file-block "nested.csv"))
                              "/copies/nested.csv"))
                 (aref (content-block-content (aref content 3)) 0)))
      ;; the durable message is untouched: projection returns shallow copies
      (is (eq :file (content-block-type (aref durable 0)))))))

(test project-files-to-text-returns-file-free-history-unchanged
  (let ((messages (vector (user-message (text-block "hi")))))
    (is (eq messages (project-files-to-text messages (lambda (ref) (declare (ignore ref)) "/p"))))))
