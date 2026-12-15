;;;; store.lisp --- publication, references, and the raster judgements

(in-package #:eikonal.harness.native.attachment-local/tests)

(in-suite attachment-local-suite)

;;; ---------------------------------------------------------------------------
;;; References and paths
;;; ---------------------------------------------------------------------------

(test a-reference-must-carry-a-lowercase-digest
  (let ((ref (digest-ref (octets "x"))))
    (is (string= (sha256-hex (octets "x")) (ensure-image-reference ref))))
  (dolist (id (list "sha256:abc"
                    "md5:0000000000000000000000000000000000000000000000000000000000000000"
                    (format nil "sha256:~a" (make-string 64 :initial-element #\A))
                    (format nil "sha256:~a" (make-string 63 :initial-element #\a))
                    nil))
    (is (eq :invalid-attachment-ref
            (error-code (lambda ()
                          (ensure-image-reference (list :attachment-id id))))))))

(test a-reference-digest-must-be-ascii-hexadecimal
  "The original's `[a-f0-9]{64}' class, which DIGIT-CHAR-P cannot stand in for: it
accepts every Unicode decimal digit."
  (let ((ref (digest-ref (octets "x"))))
    (is (string= (sha256-hex (octets "x")) (ensure-image-reference ref))))
  (let ((id (format nil "sha256:~a~a" (make-string 63 :initial-element #\a)
                    (code-char #x0664))))
    (is (eq :invalid-attachment-ref
            (error-code (lambda ()
                          (ensure-image-reference (list :attachment-id id))))))))

(test a-reference-whose-byte-count-is-not-a-number-is-corrupt-not-a-type-error
  "A durable reference's byte count is validated data: a missing or non-numeric
one is a mismatch the original reports as corruption, not a type error."
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "counted"))
         (ref (digest-ref data))
         (id (image-attachment-ref-attachment-id ref)))
    (dolist (bytes (list nil "7"))
      (let ((malformed (list :attachment-id id :media-type "image/png"
                             :bytes bytes :width 8 :height 8)))
        (is (eq :attachment-corrupt
                (error-code (lambda ()
                              (commit-prepared-image-file
                               root (list :data data :ref malformed))))))))))

(test a-name-wrapped-in-unicode-whitespace-is-stripped
  "`String.prototype.trim' removes the whole WhiteSpace set, not only ASCII
whitespace, so a no-break space must not reach a stored leaf name."
  (let ((nbsp (string (code-char #x00A0))))
    (is (string= "x" (display-name (concatenate 'string nbsp "x" nbsp))))
    (is (string= "x" (display-name (concatenate 'string (string (code-char #xFEFF)) "x"))))))

(test a-file-reference-must-carry-a-sanitized-name
  (let ((ref (list :attachment-id (format nil "sha256:~a" (sha256-hex (octets "x")))
                   :name "notes.txt"
                   :bytes 1)))
    (is (string= (sha256-hex (octets "x")) (ensure-file-reference ref))))
  ;; A name that is not the sanitized leaf of itself is refused rather than
  ;; resolved, so a client path can never be smuggled through a reference.
  (is (eq :invalid-attachment-ref
          (error-code (lambda ()
                        (ensure-file-reference
                         (list :attachment-id (format nil "sha256:~a" (sha256-hex (octets "x")))
                               :name "../escape.txt"
                               :bytes 1)))))))

(test the-paths-are-digest-derived
  (let* ((data (octets "object"))
         (ref (digest-ref data))
         (sha256 (sha256-hex data)))
    (is (string= (format nil "/root/objects/~a/~a" (subseq sha256 0 2) sha256)
                 (normalized-image-path "/root" ref)))
    (is (string= (format nil "/root/file-objects/~a/~a" (subseq sha256 0 2) sha256)
                 (stored-file-object-path "/root" sha256)))
    (is (string= (format nil "/root/files/~a/~a/report.txt" (subseq sha256 0 2) sha256)
                 (stored-file-path "/root" (list :attachment-id (format nil "sha256:~a" sha256)
                                                 :name "report.txt"
                                                 :bytes 6))))))

(test a-display-name-keeps-a-leaf-and-drops-a-client-path
  (is (equal "photo.png" (display-name "photo.png")))
  (is (equal "photo.png" (display-name "C:\\Users\\me\\photo.png")))
  (is (equal "photo.png" (display-name "/home/me/photo.png")))
  (is (null (display-name "")))
  (is (null (display-name (format nil "~a" (code-char 7))))))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(test an-immutable-object-is-published-read-only-and-deduplicated
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "immutable"))
         (sha256 (sha256-hex data))
         (object (stored-file-object-path root sha256)))
    (publish-immutable-object root object data sha256)
    (is (probe-file object))
    (is (= #o400 (permission-bits object)))
    (is (same data (read-octets object)))
    ;; The staging directory is empty again: the staged name is gone.
    (is (null (uiop:directory-files (uiop:ensure-directory-pathname
                                     (format nil "~a/tmp" root)))))
    ;; Publishing equal bytes again is a deduplication, not a failure.
    (publish-immutable-object root object data sha256)
    (is (same data (read-octets object)))
    (is (= #o400 (permission-bits object)))))

(test publication-refuses-bytes-that-do-not-match-the-stated-digest
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "immutable")))
    (is (eq :attachment-corrupt
            (error-code (lambda ()
                          (publish-immutable-object
                           root (stored-file-object-path root (make-string 64 :initial-element #\0))
                           data (make-string 64 :initial-element #\0))))))))

(test an-alias-is-a-second-read-only-name-for-one-object
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "aliased"))
         (sha256 (sha256-hex data))
         (object (stored-file-object-path root sha256))
         (alias (format nil "~a/files/~a/~a/alias.txt" root (subseq sha256 0 2) sha256)))
    (publish-immutable-object root object data sha256)
    (publish-immutable-alias root object alias sha256)
    (is (= #o400 (permission-bits alias)))
    (is (same data (read-octets alias)))
    ;; A conflicting alias refuses rather than replacing the existing name.
    (is (eq :attachment-corrupt
            (error-code (lambda ()
                          (publish-immutable-alias root object alias
                                                   (make-string 64 :initial-element #\f))))))))

(test a-streamed-object-is-addressed-by-what-it-did-not-know-in-advance
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (chunks (vector (octets "one") (octets "two") (octets "three")))
         (whole (octets "onetwothree"))
         (sha256 (sha256-hex whole))
         (object (stored-file-object-path root sha256)))
    (let ((stored (publish-immutable-object-stream
                   root chunks
                   (lambda (digest bytes)
                     (is (= 11 bytes))
                     (stored-file-object-path root digest)))))
      (is (string= sha256 (getf stored :sha256)))
      (is (= 11 (getf stored :bytes))))
    (is (same whole (read-octets object)))))

;;; ---------------------------------------------------------------------------
;;; The prepared image
;;; ---------------------------------------------------------------------------

(test a-prepared-image-is-verified-against-its-reference-before-publication
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "pretend-png"))
         (ref (digest-ref data)))
    (is (same ref (commit-prepared-image-file root (list :data data :ref ref))))
    (is (same data (read-octets (normalized-image-path root ref))))
    (is (= #o400 (permission-bits (normalized-image-path root ref))))
    ;; Bytes that no longer match the reference are refused after the fact.
    (let ((other (digest-ref (octets "different"))))
      (is (eq :attachment-corrupt
              (error-code (lambda ()
                            (commit-prepared-image-file
                             root (list :data data :ref (list :attachment-id (image-attachment-ref-attachment-id other)
                                                              :media-type "image/png"
                                                              :bytes (length data)
                                                              :width 8 :height 8))))))))))

(defun png-bytes (&key (width 8) (height 8) (color-type 6) (bit-depth 8))
  "A PNG header whose IHDR states WIDTH x HEIGHT and COLOR-TYPE.

Only the signature and the IHDR chunk are present: the probe reads a header, not
a pixel stream, and the read path only compares those header facts."
  (let ((data (make-array 29 :element-type '(unsigned-byte 8) :initial-element 0)))
    (setf (aref data 0) #x89)
    (loop for index from 0 below 3
          do (setf (aref data (1+ index)) (char-code (char "PNG" index))))
    (setf (aref data 4) 13) (setf (aref data 5) 10)
    (setf (aref data 6) 26) (setf (aref data 7) 10)
    ;; IHDR's length word (bytes 8-11) must be 13 so the chunk walk reaches
    ;; the chunk after it; the signature already occupies 4-7.
    (setf (aref data 8) 0) (setf (aref data 9) 0)
    (setf (aref data 10) 0) (setf (aref data 11) 13)
    (loop for index from 0 below 4
          do (setf (aref data (+ 12 index)) (char-code (char "IHDR" index))))
    (setf (aref data 16) 0) (setf (aref data 17) 0)
    (setf (aref data 18) (ash width -8)) (setf (aref data 19) (logand width #xFF))
    (setf (aref data 20) 0) (setf (aref data 21) 0)
    (setf (aref data 22) (ash height -8)) (setf (aref data 23) (logand height #xFF))
    (setf (aref data 24) bit-depth)
    (setf (aref data 25) color-type)
    data))

(defun png-text-bytes (&key (bit-depth 8) (color-type 6))
  "PNG header plus a tEXt chunk, for the metadata refusal."
  (concatenate '(vector (unsigned-byte 8))
               (png-bytes :bit-depth bit-depth :color-type color-type)
               ;; IHDR's CRC placeholder: the next chunk starts at byte 33,
               ;; where the probe expects its length word.
               (vector 0 0 0 0)
               (vector 0 0 0 4)
               (map 'vector #'char-code "tEXt")
               (vector 65 0 66 0)
               (vector 0 0 0 0)))

(test the-header-probe-reads-the-four-admitted-formats
  ;; PNG: geometry and alpha from IHDR; a tRNS chunk or an alpha colour type.
  (let ((facts (probe-image (png-bytes :width 8 :height 6))))
    (is (equal "image/png" (detected-image-media-type facts)))
    (is (= 8 (detected-image-width facts)))
    (is (= 6 (detected-image-height facts)))
    (is (detected-image-has-alpha facts)))
  (is (not (detected-image-has-alpha (probe-image (png-bytes :color-type 2)))))
  ;; GIF: the logical screen descriptor.
  (let ((facts (probe-image (concatenate '(vector (unsigned-byte 8))
                                         (octets "GIF89a")
                                         (vector 8 0 6 0 0 0 0)))))
    (is (equal "image/gif" (detected-image-media-type facts)))
    (is (= 8 (detected-image-width facts)))
    (is (= 6 (detected-image-height facts))))
  ;; JPEG: the first start-of-frame segment.
  (let ((facts (probe-image (vector #xFF #xD8 #xFF #xC0 0 17 8 0 6 0 8 0 3 0 0 0 0))))
    (is (equal "image/jpeg" (detected-image-media-type facts)))
    (is (= 8 (detected-image-width facts)))
    (is (= 6 (detected-image-height facts))))
  ;; An unrecognized byte string is refused rather than guessed.
  (is (eq :attachment-corrupt
          (error-code (lambda () (probe-image (octets "not-a-raster")))))))

(test the-png-probe-reads-the-ihdr-bit-depth
  ;; 8-bit passes through; 16-bit and sub-8-bit must be visible in the facts so
  ;; normalization sends them through the external encoder.
  (is (eq :uchar (detected-image-depth (probe-image (png-bytes :bit-depth 8)))))
  (is (eq :ushort (detected-image-depth
                   (probe-image (png-bytes :bit-depth 16 :color-type 2)))))
  (is (eq :unsupported (detected-image-depth
                        (probe-image (png-bytes :bit-depth 1 :color-type 0))))))

(defun local-signalled-condition (thunk)
  "The condition THUNK signalled, or NIL; the local suite has no shared helper."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(test unsupported-normalizations-refuse-with-a-readable-reason
  ;; With no encoder installed the old readable refusal is preserved: the
  ;; condition names the obstacle rather than claiming the bytes are malformed.
  (let* ((limits (list :max-image-bytes (* 20 1024 1024)
                       :max-images-per-message 1
                       :max-message-image-bytes (* 20 1024 1024)
                       :max-image-pixels 64000000
                       :max-image-dimension 8192
                       :media-types #("image/png" "image/gif")))
         (policy (make-normalization-policy (* 2048 2048) 8192 (* 4 1024 1024)))
         (cases (list (list "16-bit PNG" "image/png"
                            (png-bytes :bit-depth 16 :color-type 2))
                      (list "metadata" "image/png" (png-text-bytes))
                      (list "GIF" "image/gif"
                            (concatenate '(vector (unsigned-byte 8))
                                         (octets "GIF89a")
                                         (vector 8 0 6 0 0 0 0))))))
    (let ((*image-encoder-executable* nil))
      (dolist (case cases)
        (let ((condition
                (local-signalled-condition
                 (lambda ()
                   (prepare-image-file
                    (list :data (third case) :media-type (second case))
                    limits policy)))))
          (is (eikonal.harness.native.attachment:is-attachment-error condition))
          (is (eq :attachment-write-failed
                  (eikonal.harness.native.attachment:attachment-error-code condition)))
          (is (search (first case)
                      (eikonal.harness.native.attachment:attachment-error-message condition))))))))

(test reading-a-missing-or-corrupt-image-fails-closed
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (missing (digest-ref (octets "absent"))))
    (is (eq :attachment-not-found
            (error-code (lambda () (read-image-file root missing)))))
    ;; A valid object is digest-verified and then refused because its bytes are
    ;; not a raster this backend recognizes.
    (let* ((data (octets "stored-image"))
           (ref (digest-ref data)))
      (publish-immutable-object root (normalized-image-path root ref) data (sha256-hex data))
      (is (eq :attachment-corrupt (error-code (lambda () (read-image-file root ref)))))
      ;; Corrupt bytes behind a correct reference are caught by the digest.
      (sb-posix:chmod (normalized-image-path root ref) #o600)
      (with-open-file (stream (normalized-image-path root ref)
                              :direction :output :if-exists :supersede
                              :element-type '(unsigned-byte 8))
        (write-sequence (octets "corrupted") stream))
      (is (eq :attachment-corrupt (error-code (lambda () (read-image-file root ref))))))))

(test a-stored-image-is-read-once-its-header-matches-the-reference
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (png-bytes))
         (ref (digest-ref data)))
    (publish-immutable-object root (normalized-image-path root ref) data (sha256-hex data))
    (is (same data (getf (read-image-file root ref) :data)))
    ;; A reference whose geometry disagrees with the header is corruption, even
    ;; though the bytes and the digest are exactly right.
    (let ((wrong (list :attachment-id (image-attachment-ref-attachment-id ref)
                       :media-type "image/png"
                       :bytes (length data)
                       :width 6 :height 8)))
      (is (eq :attachment-corrupt (error-code (lambda () (read-image-file root wrong))))))))

;;; ---------------------------------------------------------------------------
;;; The raster judgements
;;; ---------------------------------------------------------------------------

(defun detected (&key (media-type "image/png") (width 8) (height 8)
                        animated carries-metadata (depth :uchar) (space :srgb) has-alpha)
  (make-detected-image :media-type media-type :width width :height height
                       :animated animated :carries-metadata carries-metadata
                       :depth depth :space space :has-alpha has-alpha))

(test a-clean-source-passes-through-and-anything-else-does-not
  (let ((policy (make-normalization-policy (* 2048 2048) 8192 (* 4 1024 1024))))
    (is (can-pass-through-normalization (detected) 100 policy))
    (is (not (can-pass-through-normalization (detected :media-type "image/gif") 100 policy)))
    (is (not (can-pass-through-normalization (detected :animated t) 100 policy)))
    (is (not (can-pass-through-normalization (detected :carries-metadata t) 100 policy)))
    (is (not (can-pass-through-normalization (detected :depth :ushort) 100 policy)))
    (is (not (can-pass-through-normalization (detected :space "b-w") 100 policy)))
    (is (not (can-pass-through-normalization (detected) (1+ (* 4 1024 1024)) policy)))
    (is (not (can-pass-through-normalization (detected :width 4096 :height 4096) 100 policy)))
    (is (not (can-pass-through-normalization (detected :width 9000 :height 1) 100 policy)))
    ;; A source that passes through is answered byte-identically.
    (let* ((data (octets "clean"))
           (normalized (normalize-image data (detected) policy)))
      (is (eq data (getf normalized :data)))
      (is (string= "image/png" (getf normalized :media-type)))
      (is (= 8 (getf normalized :width)))
      (is (= 8 (getf normalized :height))))
    ;; A source that cannot is where the native library would be needed.
    (is (eq :attachment-write-failed
            (error-code (lambda () (normalize-image (octets "dirty") (detected :animated t) policy)))))))

(test the-normalized-target-scales-by-pixels-then-by-the-long-edge
  (let ((policy (make-normalization-policy (* 100 100) 200 1000)))
    ;; 400x100 = 40000 pixels is inside the budget, so only the long edge moves.
    (is (same (list :width 200 :height 50)
              (initial-dimensions (detected :width 400 :height 100) policy)))
    ;; 1000x1000 is over the pixel budget; the budget scales it to 100x100.
    (is (same (list :width 100 :height 100)
              (initial-dimensions (detected :width 1000 :height 1000) policy)))
    ;; The long-edge cap bounds an extreme aspect ratio without collapsing the
    ;; short edge below one pixel.
    (is (same (list :width 200 :height 1)
              (initial-dimensions (detected :width 1000 :height 1) policy)))))

(test alpha-compatibility-admits-only-the-opaque-webp-omission
  (is (encoded-alpha-is-compatible :unspecified (detected :has-alpha t)))
  (is (encoded-alpha-is-compatible t (detected :has-alpha t)))
  (is (encoded-alpha-is-compatible nil (detected :has-alpha nil)))
  (is (not (encoded-alpha-is-compatible t (detected :media-type "image/png" :has-alpha nil))))
  ;; Sharp may drop an all-opaque alpha plane from WebP output only.
  (is (encoded-alpha-is-compatible t (detected :media-type "image/webp" :has-alpha nil)))
  (is (not (encoded-alpha-is-compatible nil (detected :has-alpha t)))))

(test detect-image-reads-headers-and-refuses-unrecognized-bytes
  ;; Admission is header-only in this build: the four admitted formats are read
  ;; from their headers, and anything else is caller-correctable `:invalid-image'
  ;; (the stored-read probe keeps its `:attachment-corrupt' vocabulary).
  (is (eq :invalid-image (error-code (lambda () (detect-image (octets "x"))))))
  (is (eq :attachment-corrupt (error-code (lambda () (probe-image (octets "x"))))))
  (let ((facts (detect-image (png-bytes :width 8 :height 6))))
    (is (equal "image/png" (detected-image-media-type facts)))
    (is (= 8 (detected-image-width facts)))
    (is (= 6 (detected-image-height facts))))
  ;; The deployment ceilings are judged from the header, before any storage.
  (is (eq :image-too-many-pixels
          (error-code (lambda ()
                        (detect-image (png-bytes :width 100 :height 100)
                                      (list :max-pixels 100))))))
  (is (eq :image-dimension-too-large
          (error-code (lambda ()
                        (detect-image (png-bytes :width 100 :height 1)
                                      (list :max-dimension 50)))))))

;;; ---------------------------------------------------------------------------
;;; Preparing one image
;;; ---------------------------------------------------------------------------

(test the-byte-limit-is-judged-before-any-decode
  (let* ((limits (list :max-image-bytes 4
                       :max-images-per-message 1
                       :max-message-image-bytes 4
                       :max-image-pixels 1
                       :max-image-dimension 1
                       :media-types #("image/png")))
         (policy (make-normalization-policy 1 1 1)))
    (is (eq :image-too-large
            (error-code (lambda ()
                          (prepare-image-file (list :data (octets "12345") :media-type "image/png")
                                               limits policy)))))
    ;; An empty payload is refused before the decoder, exactly as the original's
    ;; metadata inspection does: the refusal is caller-correctable.
    (is (eq :invalid-image
            (error-code (lambda ()
                          (prepare-image-file
                           (list :data (make-array 0 :element-type '(unsigned-byte 8))
                                 :media-type "image/png")
                           limits policy)))))
    ;; Inside the limit the header is read; bytes that are not a supported raster
    ;; are refused as an invalid image.
    (is (eq :invalid-image
            (error-code (lambda ()
                          (prepare-image-file (list :data (octets "1234") :media-type "image/png")
                                               limits policy)))))))

(test a-clean-header-source-is-prepared-and-passes-through
  ;; The bytes are admitted verbatim (the model receives exactly the file), and
  ;; the reference carries the header facts plus the digest.
  (let* ((data (png-bytes :width 8 :height 6))
         (limits (list :max-image-bytes (* 20 1024 1024)
                       :max-images-per-message 1
                       :max-message-image-bytes (* 20 1024 1024)
                       :max-image-pixels 64000000
                       :max-image-dimension 8192
                       :media-types #("image/png")))
         (policy (make-normalization-policy (* 2048 2048) 8192 (* 4 1024 1024)))
         (prepared (prepare-image-file (list :data data :media-type "image/png"
                                              :name "tiny.png")
                                        limits policy))
         (ref (getf prepared :ref)))
    (is (equalp data (getf prepared :data)))
    (is (equal "image/png" (image-attachment-ref-media-type ref)))
    (is (= 8 (image-attachment-ref-width ref)))
    (is (= 6 (image-attachment-ref-height ref)))
    (is (= (length data) (image-attachment-ref-bytes ref)))
    (is (string= (sha256-hex data)
                 (subseq (image-attachment-ref-attachment-id ref) 7)))
    (is (equal "tiny.png" (image-attachment-ref-name ref)))
    ;; Pass-through keeps the source dimensions, so no originalDimensions.
    (is (null (image-attachment-ref-original-dimensions ref)))
    ;; A declared type that disagrees with the bytes is a mismatch.
    (is (eq :image-type-mismatch
            (error-code (lambda ()
                          (prepare-image-file (list :data data :media-type "image/jpeg")
                                              limits policy)))))))
