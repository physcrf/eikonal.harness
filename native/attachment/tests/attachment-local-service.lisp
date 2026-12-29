;;;; service.lisp --- the mounted provider over the seam

(in-package #:eikonal.harness.native.attachment-local/tests)

(in-suite attachment-local-suite)

;;; ---------------------------------------------------------------------------
;;; Configuration and limits
;;; ---------------------------------------------------------------------------

(test every-omitted-limit-is-resolved-explicitly
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory)
      (declare (ignore ctx))
      (is (same (list :max-image-bytes +default-max-image-bytes+
                      :max-images-per-message +default-max-images-per-message+
                      :max-message-image-bytes +default-max-message-image-bytes+
                      :max-image-pixels +default-max-image-pixels+
                      :max-image-dimension +default-max-image-dimension+
                      :media-types #("image/png" "image/jpeg" "image/webp" "image/gif"))
                  (attachment-store-image-limits store)))
      (let ((policy (local-attachment-normalization-policy store)))
        (is (= +default-normalized-image-max-pixels+ (normalization-policy-max-pixels policy)))
        (is (= +default-normalized-image-max-dimension+ (normalization-policy-max-dimension policy)))
        (is (= +default-normalized-image-max-bytes+ (normalization-policy-max-bytes policy))))
      (is (= +default-image-compression-concurrency+
             (local-attachment-image-compression-concurrency store)))
      (is (string= (format nil "~a/attachments/v1" directory) (local-attachment-root store)))
      (is (string= (format nil "~a/cache/attachments" directory)
                   (local-attachment-cache-root store))))))

(test explicit-limits-replace-the-defaults
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory :max-image-bytes 7 :max-images-per-message 2
                                                       :image-compression-concurrency 3)
      (declare (ignore ctx))
      (let ((limits (attachment-store-image-limits store)))
        (is (= 7 (image-attachment-limits-max-image-bytes limits)))
        (is (= 2 (image-attachment-limits-max-images-per-message limits))))
      (is (= 3 (local-attachment-image-compression-concurrency store))))))

(test a-configuration-outside-the-concurrency-range-is-refused
  ;; Through the lifecycle first: activation resolves the configuration, so the
  ;; mount fails and the fiber carries the reason.
  (multiple-value-bind (ctx store fiber) (boot-fiber (list :dsh-home (make-scratch-dir)
                                                           :image-compression-concurrency 9))
    (declare (ignore ctx store))
    (is (not (null (host:fiber-error fiber)))))
  ;; And again in ACTIVATE, so a programmatic configuration that never went
  ;; through a mount cannot install an unusable bound.
  (is (typep (handler-case
                 (progn (activate (make-instance 'local-attachment-store
                                                 :configuration
                                                 (make-attachment-local-config
                                                  (list :dsh-home (make-scratch-dir)
                                                        :image-compression-concurrency 0))))
                        nil)
               (configuration-error (condition) condition))
             'configuration-error))
  (is (search "must be an integer from 1 through 8"
              (error-text (lambda ()
                            (activate (make-instance 'local-attachment-store
                                                     :configuration
                                                     (make-attachment-local-config
                                                      (list :dsh-home (make-scratch-dir)
                                                            :image-compression-concurrency 0)))))))))

;;; ---------------------------------------------------------------------------
;;; Files through the seam
;;; ---------------------------------------------------------------------------

(test a-file-round-trips-through-the-service-boundary
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory)
      (declare (ignore ctx))
      (let* ((data (octets "service bytes"))
             (ref (attachment-store-save-file store (list :data data :name "notes.txt"))))
        (is (string= (sha256-hex data) (subseq (file-attachment-ref-attachment-id ref) 7)))
        ;; The seam's own host-path member derives the provider-owned path.
        (let ((host (attachment-store-file-host-path store ref)))
          (is (string= (stored-file-path (local-attachment-root store) ref) host))
          (is (same data (read-octets host))))
        (is (same data (apply #'concatenate '(vector (unsigned-byte 8))
                                    (drain-chunks (attachment-store-read-file-stream store ref)))))
        ;; The image host-path member derives the normalized object's path from
        ;; the reference without reading it, exactly as the file one does.
        (let* ((image (digest-ref data))
               (derived (attachment-store-image-host-path store image)))
          (is (string= (normalized-image-path (local-attachment-root store) image) derived)))))))

(test a-wire-file-upload-is-decoded-and-committed
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory)
      (declare (ignore ctx))
      (let* ((data (octets "uploaded"))
             (ref (attachment-store-admit-encoded-file
                   store (list :data (eikonal.harness.util.crypto:bytes-to-base64 data)
                               :name "upload.bin"))))
        (is (= (length data) (file-attachment-ref-bytes ref)))
        (is (same data (read-octets (stored-file-path (local-attachment-root store) ref))))))))

;;; ---------------------------------------------------------------------------
;;; Images through the seam
;;; ---------------------------------------------------------------------------

(test the-seam-refuses-an-oversized-batch-before-any-decode
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory :max-images-per-message 1)
      (declare (ignore ctx))
      (is (eq :too-many-images
              (error-code (lambda ()
                            (attachment-store-validate-image-batch
                             store (vector (list :data (octets "a") :media-type "image/png")
                                           (list :data (octets "b") :media-type "image/png")))))))))
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory :max-message-image-bytes 2)
      (declare (ignore ctx))
      (is (eq :images-too-large
              (error-code (lambda ()
                            (attachment-store-validate-image-batch
                             store (vector (list :data (octets "abc") :media-type "image/png"))))))))))

(test the-image-members-judge-limits-then-headers
  (let* ((directory (make-scratch-dir)))
    (multiple-value-bind (ctx store) (boot-at directory :max-image-bytes 4)
      (declare (ignore ctx))
      ;; The byte limit is judged first and is caller-correctable.
      (is (eq :image-too-large
              (error-code (lambda ()
                            (attachment-store-validate-image
                             store (list :data (octets "12345") :media-type "image/png"))))))
      (is (eq :image-too-large
              (error-code (lambda ()
                            (attachment-store-save-image
                             store (list :data (octets "12345") :media-type "image/png"))))))
      ;; Everything past it reads the header; bytes that are not a supported
      ;; raster are refused as an invalid image.
      (is (eq :invalid-image
              (error-code (lambda ()
                            (attachment-store-validate-image
                             store (list :data (octets "1234") :media-type "image/png"))))))
      (is (eq :invalid-image
              (error-code (lambda ()
                            (attachment-store-save-image
                             store (list :data (octets "1234") :media-type "image/png"))))))
      ;; A prompt with an image part reaches the same refusal; a text-only prompt
      ;; never touches storage.
      (is (eq :invalid-image
              (error-code (lambda ()
                            (attachment-store-admit-prompt-content
                             store (vector (list :type :image :media-type "image/png"
                                                 :data "aGk=")))))))
      (is (same (vector (list :type :text :text "hello"))
                (attachment-store-admit-prompt-content
                 store (vector (list :type :text :text "hello"))))))))

(test a-clean-image-round-trips-through-the-service
  ;; The header-admitted source is stored verbatim and read back header-verified.
  ;; This is the path `read_image' takes for a screenshot.
  (let* ((directory (make-scratch-dir))
         (data (png-bytes :width 8 :height 6)))
    (multiple-value-bind (ctx store) (boot-at directory)
      (declare (ignore ctx))
      (let* ((ref (attachment-store-save-image
                   store (list :data data :media-type "image/png" :name "tiny.png")))
             (stored (attachment-store-read-image store ref)))
        (is (equal "image/png" (image-attachment-ref-media-type ref)))
        (is (= 8 (image-attachment-ref-width ref)))
        (is (= 6 (image-attachment-ref-height ref)))
        (is (equalp data (stored-image-attachment-data stored)))))))

;;; ---------------------------------------------------------------------------
;;; Request images
;;; ---------------------------------------------------------------------------

(test the-variant-identity-covers-every-transform-input
  (let* ((ref (digest-ref (octets "image")))
         (target (list :width 100 :height 50 :max-bytes 1000))
         (id (request-image-variant-id ref target)))
    (is (string= "sha256:" (subseq id 0 7)))
    (is (= 71 (length id)))
    ;; Deterministic: the same inputs name the same variant.
    (is (string= id (request-image-variant-id ref target)))
    ;; Every input moves the identity.
    (is (not (string= id (request-image-variant-id
                          (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\b))
                                :media-type "image/png" :bytes 5 :width 8 :height 8)
                          target))))
    (is (not (string= id (request-image-variant-id
                          ref (list :width 101 :height 50 :max-bytes 1000)))))))

(test the-variant-identity-is-the-one-a-javascript-build-computes
  "The descriptor text and its digest were checked against node's JSON.stringify
plus SHA-256; this constant pins the key order and the compact array spelling, so a
regression cannot hide behind the determinism-only assertions above."
  (let ((ref (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\a))
                   :media-type "image/png" :bytes 5 :width 8 :height 8))
        (target (list :width 100 :height 50 :max-bytes 1000)))
    (is (string= "sha256:3eb368f0d5b06133d13dc817f2b49cb0704c96c89ed480c880b0f862e6cd7017"
                (request-image-variant-id ref target)))))

(test a-target-member-above-the-javascript-safe-integer-range-is-refused
  "Upstream asks `Number.isSafeInteger', so 2^60 is refused there and a positive
integer test alone would accept it here."
  (is (eq :invalid-attachment-ref
          (error-code (lambda ()
                        (validate-image-request-target
                         (list :width (ash 1 60) :height 1 :max-bytes 1)))))))

(test an-aborted-signal-is-signalled-before-any-work
  (let ((signal (eikonal.harness.util.timeout:make-abort-signal)))
    (eikonal.harness.util.timeout:abort-signal-abort signal "cancelled")
    (is (search "cancelled" (error-text (lambda () (throw-if-aborted signal)))))
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory)))
      (is (search "cancelled"
                  (error-text (lambda ()
                                (save-file-stream-verbatim
                                 root (list :data (vector (octets "x")) :signal signal)))))))))

(test a-request-target-is-refused-unless-every-member-is-a-positive-integer
  (is (null (validate-image-request-target (list :width 1 :height 1 :max-bytes 1))))
  (dolist (target (list (list :width 0 :height 1 :max-bytes 1)
                        (list :width 1 :height -1 :max-bytes 1)
                        (list :width 1 :height 1 :max-bytes 1.5)))
    (is (eq :invalid-attachment-ref
            (error-code (lambda () (validate-image-request-target target)))))))

(test deriving-a-request-image-passes-through-a-normal-still-image
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (png-bytes :width 8 :height 8))
         (ref (digest-ref data))
         (request (read-request-image-file
                   root (list :ref ref :data data)
                   (list :width 8 :height 8 :max-bytes 4096))))
    (is (equal "image/png" (getf request :media-type)))
    (is (equalp data (getf request :data)))
    (is (stringp (getf request :variant-id)))
    (is (= 8 (getf request :width)))
    (is (= 8 (getf request :height)))))

(test deriving-a-request-image-refuses-when-a-transform-is-needed
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (png-bytes :width 8 :height 8))
         (ref (digest-ref data)))
    (is (eq :attachment-write-failed
            (error-code (lambda ()
                          (read-request-image-file
                           root (list :ref ref :data data)
                           (list :width 4096 :height 4096 :max-bytes 10))))))))
