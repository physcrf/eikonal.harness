;;;; image.lisp --- real decode/re-encode cases through the external encoder

(in-package #:eikonal.harness.native.attachment-local/tests)

(in-suite attachment-local-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defmacro with-external-image-encoder (&body body)
  "Run BODY when ImageMagick is installed, otherwise record a clean skip."
  `(if (image-encoder-available-p)
       (progn ,@body)
       (skip "ImageMagick is not installed; skipping external raster encoder cases.")))

(defun magick-run (arguments)
  "Run the resolved ImageMagick with ARGUMENTS, signalling on failure."
  (uiop:run-program (cons (image-encoder-executable) arguments)
                    :output :string
                    :error-output :string
                    :ignore-error-status nil))

(defun raster-fixture (directory name &rest arguments)
  "Generate NAME under DIRECTORY with ImageMagick ARGUMENTS, answering its bytes."
  (let ((path (format nil "~a/~a" (strip-slashes directory) name)))
    (magick-run (append arguments (list path)))
    (read-octets path)))

(defun reference-for (data media-type width height)
  "A reference matching DATA's digest and stated facts."
  (list :attachment-id (format nil "sha256:~a" (sha256-hex data))
        :media-type media-type
        :bytes (length data)
        :width width
        :height height))

(defun exif-app1-segment (orientation)
  "A JPEG APP1 segment carrying one little-endian Exif orientation tag."
  (let* ((payload
          (concatenate '(vector (unsigned-byte 8))
                       (map '(vector (unsigned-byte 8)) #'char-code "Exif")
                       (vector 0 0)
                       ;; TIFF header: little-endian, magic 42, IFD0 at 8.
                       (vector #x49 #x49 #x2A 0 #x08 0 0 0)
                       ;; One IFD entry: tag 0x0112, SHORT, count 1.
                       (vector #x01 0 #x12 #x01 #x03 0 #x01 0 0 0
                               orientation 0 0 0)
                       ;; No next IFD.
                       (vector 0 0 0 0)))
        (length-word (+ 2 (length payload))))
    (concatenate '(vector (unsigned-byte 8))
                 (vector #xFF #xE1
                         (ash length-word -8) (logand length-word #xFF))
                 payload)))

(defun jpeg-with-orientation (data orientation)
  "DATA's JPEG bytes with an Exif orientation segment after the SOI marker."
  (concatenate '(vector (unsigned-byte 8))
               (subseq data 0 2)
               (exif-app1-segment orientation)
               (subseq data 2)))

;;; ---------------------------------------------------------------------------
;;; Normalization
;;; ---------------------------------------------------------------------------

(test normalizing-real-png-and-jpeg-inputs-reencodes-and-strips-metadata
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (policy (make-normalization-policy 1000000 4096 (* 4 1024 1024)))
           (png (raster-fixture directory "meta.png"
                                "-size" "24x16" "xc:red"
                                "-set" "comment" "fixture-secret-png"))
           (jpeg (raster-fixture directory "meta.jpg"
                                 "-size" "24x16" "xc:blue"
                                 "-set" "comment" "fixture-secret-jpeg")))
      (dolist (case (list (list png (detect-image png))
                          (list jpeg (detect-image jpeg))))
        (let ((source (first case))
              (facts (second case)))
          (is (detected-image-carries-metadata facts))
          (let* ((normalized (normalize-image source facts policy))
                 (data (getf normalized :data))
                 (out-facts (detect-image data)))
            (is (not (detected-image-carries-metadata out-facts)))
            (is (eq :uchar (detected-image-depth out-facts)))
            (is (eq :srgb (detected-image-space out-facts)))
            (is (equal (getf normalized :media-type)
                       (detected-image-media-type out-facts)))
            (is (= (getf normalized :width) (detected-image-width out-facts)))
            (is (= (getf normalized :height) (detected-image-height out-facts)))
            (is (member (detected-image-media-type out-facts)
                        '("image/jpeg" "image/webp")
                        :test #'string=))
            (is (not (equalp source data)))))))))

(test normalizing-strips-an-icc-profile-input
  (with-external-image-encoder
    (let ((profile (first (remove-if-not
                          #'probe-file
                          '("/usr/share/color/icc/sRGB.icc"
                            "/usr/share/color/icc/sRGB2014.icc"
                            "/usr/share/color/icc/sRGB-v2-magic.icc")))))
      (if (null profile)
          (skip "No sRGB ICC profile fixture is installed; skipping the ICC case.")
          (let* ((directory (make-scratch-dir))
                 (source (raster-fixture directory "icc.png"
                                         "-size" "16x16" "xc:red"
                                         "-profile" (namestring profile)))
                 (facts (detect-image source)))
            (is (detected-image-carries-metadata facts))
            (let* ((normalized (normalize-image
                                source facts
                                (make-normalization-policy 1000000 4096
                                                           (* 4 1024 1024))))
                   (out-facts (detect-image (getf normalized :data))))
              (is (not (detected-image-carries-metadata out-facts)))
              (is (member (detected-image-media-type out-facts)
                          '("image/jpeg" "image/webp")
                          :test #'string=))))))))

(test normalizing-strips-an-icc-profile-from-webp-input
  (with-external-image-encoder
    (let ((profile (first (remove-if-not
                          #'probe-file
                          '("/usr/share/color/icc/sRGB.icc"
                            "/usr/share/color/icc/sRGB2014.icc"
                            "/usr/share/color/icc/sRGB-v2-magic.icc")))))
      (if (null profile)
          (skip "No sRGB ICC profile fixture is installed; skipping the WebP ICC case.")
          (let* ((directory (make-scratch-dir))
                 (source (raster-fixture directory "icc.webp"
                                         "-size" "16x16" "xc:red"
                                         "-profile" (namestring profile)))
                 (facts (detect-image source)))
            (is (equal "image/webp" (detected-image-media-type facts)))
            (is (detected-image-carries-metadata facts))
            (let* ((normalized (normalize-image
                                source facts
                                (make-normalization-policy 1000000 4096
                                                           (* 4 1024 1024))))
                   (out-facts (detect-image (getf normalized :data))))
              (is (not (detected-image-carries-metadata out-facts)))))))))

(test the-jpeg-probe-applies-exif-orientation-and-normalization-strips-it
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (base (raster-fixture directory "base.jpg"
                                 "-size" "40x20" "xc:red" "-strip"))
           (source (jpeg-with-orientation base 6))
           (facts (detect-image source))
           (normalized (normalize-image
                        source facts
                        (make-normalization-policy 1000000 4096
                                                   (* 4 1024 1024))))
           (out-facts (detect-image (getf normalized :data))))
      ;; Orientation 6 swaps the stored 40x20 axes into the perceived 20x40.
      (is (detected-image-carries-metadata facts))
      (is (= 20 (detected-image-width facts)))
      (is (= 40 (detected-image-height facts)))
      (is (= 20 (getf normalized :width)))
      (is (= 40 (getf normalized :height)))
      (is (= 20 (detected-image-width out-facts)))
      (is (= 40 (detected-image-height out-facts)))
      (is (not (detected-image-carries-metadata out-facts))))))

(test normalizing-resizes-by-initial-dimensions-and-honors-the-byte-target
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (source (raster-fixture directory "wide.png"
                                   "-size" "64x32" "xc:green"
                                   "-define" "png:color-type=2"
                                   "-depth" "8" "-strip"))
           (facts (detect-image source))
           (normalized (normalize-image
                        source facts
                        (make-normalization-policy 200 4096 65536)))
           (data (getf normalized :data))
           (out-facts (detect-image data)))
      (is (equal "image/png" (detected-image-media-type facts)))
      ;; 64x32 is over the 200-pixel budget; the aspect-preserving target is 20x10.
      (is (= 20 (getf normalized :width)))
      (is (= 10 (getf normalized :height)))
      (is (= 20 (detected-image-width out-facts)))
      (is (= 10 (detected-image-height out-facts)))
      (is (<= (length data) 65536))
      (is (eq :uchar (detected-image-depth out-facts))))))

(test normalizing-keeps-the-smallest-rung-when-no-quality-fits
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (source (raster-fixture directory "noise.png"
                                   "-size" "48x32" "plasma:fractal"
                                   "-define" "png:color-type=2"
                                   "-depth" "8" "-strip"))
           (facts (detect-image source))
           (generous (normalize-image
                      source facts
                      (make-normalization-policy 1000 4096 1000000)))
           (cramped (normalize-image
                     source facts
                     (make-normalization-policy 1000 4096 1)))
           (cramped-data (getf cramped :data)))
      (is (> (length cramped-data) 1))
      ;; The exhausted ladder keeps the smallest completed output, never larger
      ;; than the quality-85 candidate that a generous target accepts.
      (is (<= (length cramped-data) (length (getf generous :data))))
      (is (equal (getf cramped :media-type) (getf generous :media-type)))
      (is (eq :uchar (detected-image-depth (detect-image cramped-data)))))))

(test normalizing-keeps-a-transparent-source-alpha-in-webp
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (source (raster-fixture directory "alpha.png"
                                   "-size" "16x16" "xc:none"
                                   "-fill" "rgba(255,0,0,1)"
                                   "-draw" "rectangle 0,0 7,15"
                                   "-define" "png:color-type=6"
                                   "-depth" "8" "-strip"))
           (facts (detect-image source))
           (normalized (normalize-image
                        source facts
                        (make-normalization-policy 64 4096 65536)))
           (data (getf normalized :data))
           (out-facts (detect-image data)))
      (is (detected-image-has-alpha facts))
      (is (equal "image/webp" (getf normalized :media-type)))
      (is (equal "image/webp" (detected-image-media-type out-facts)))
      (is (detected-image-has-alpha out-facts)))))

(test normalizing-reencodes-a-16-bit-png-as-eight-bit
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (source (raster-fixture directory "deep.png"
                                   "-size" "16x8" "gradient:"
                                   "-depth" "16"))
           (facts (detect-image source)))
      (is (eq :ushort (detected-image-depth facts)))
      (let* ((normalized (normalize-image
                          source facts
                          (make-normalization-policy 1000000 4096
                                                     (* 4 1024 1024))))
             (data (getf normalized :data))
             (out-facts (detect-image data)))
        (is (eq :uchar (detected-image-depth out-facts)))
        (is (not (detected-image-carries-metadata out-facts)))
        (is (member (detected-image-media-type out-facts)
                    '("image/jpeg" "image/webp")
                    :test #'string=))
        (is (= 16 (getf normalized :width)))
        (is (= 8 (getf normalized :height)))))))

(test normalizing-reencodes-a-gif-to-a-single-frame
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (source (raster-fixture directory "animated.gif"
                                   "-size" "12x8" "xc:red"
                                   "-size" "12x8" "xc:blue"
                                   "-delay" "10"))
           (facts (detect-image source))
           (normalized (normalize-image
                        source facts
                        (make-normalization-policy 1000000 4096
                                                   (* 4 1024 1024))))
           (data (getf normalized :data))
           (out-facts (detect-image data)))
      (is (equal "image/gif" (detected-image-media-type facts)))
      (is (member (getf normalized :media-type)
                  '("image/jpeg" "image/webp")
                  :test #'string=))
      (is (not (detected-image-animated out-facts)))
      (is (eq :uchar (detected-image-depth out-facts)))
      (is (= 12 (getf normalized :width)))
      (is (= 8 (getf normalized :height))))))

(test a-magick-failure-is-a-readable-write-failure-not-a-crash
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (complete (raster-fixture directory "broken.gif"
                                     "-size" "8x6" "xc:red"))
           (truncated (subseq complete 0 (min 16 (length complete))))
           (facts (detect-image truncated)))
      (is (equal "image/gif" (detected-image-media-type facts)))
      (let ((condition
              (local-signalled-condition
               (lambda ()
                 (normalize-image truncated facts
                                  (make-normalization-policy 100 4096 100000))))))
        (is (eikonal.harness.native.attachment:is-attachment-error condition))
        (is (eq :attachment-write-failed (attachment-error-code condition)))
        (is (search "could not be converted"
                    (eikonal.harness.native.attachment:attachment-error-message
                     condition)))))
    ;; Unrecognized bytes still carry the caller-correctable invalid-image code.
    (let ((condition (local-signalled-condition
                      (lambda () (detect-image (octets "not-a-raster"))))))
      (is (eq :invalid-image (attachment-error-code condition))))))

;;; ---------------------------------------------------------------------------
;;; Request images
;;; ---------------------------------------------------------------------------

(test a-request-image-resizes-a-source-larger-than-the-target
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "big.png"
                                   "-size" "64x32" "xc:red"
                                   "-define" "png:color-type=2"
                                   "-depth" "8" "-strip"))
           (ref (reference-for source "image/png" 64 32))
           (target (list :width 16 :height 8 :max-bytes 4096))
           (request (read-request-image-file
                     root (list :ref ref :data source) target))
           (data (getf request :data))
           (out-facts (detect-image data)))
      (is (equal "image/png" (detected-image-media-type (detect-image source))))
      (is (equal "image/jpeg" (getf request :media-type)))
      (is (= 16 (getf request :width)))
      (is (= 8 (getf request :height)))
      (is (= 16 (detected-image-width out-facts)))
      (is (= 8 (detected-image-height out-facts)))
      ;; The larger source was actually transformed, not forwarded.
      (is (not (equalp source data)))
      (is (<= (length data) 4096))
      (is (string= (request-image-variant-id ref target)
                   (getf request :variant-id)))
      (is (not (detected-image-carries-metadata out-facts))))))

(test a-request-image-resizes-a-portrait-source-by-its-long-edge
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "tall.png"
                                   "-size" "32x64" "xc:blue"
                                   "-define" "png:color-type=2"
                                   "-depth" "8" "-strip"))
           (ref (reference-for source "image/png" 32 64))
           (target (list :width 16 :height 32 :max-bytes 4096))
           (request (read-request-image-file
                     root (list :ref ref :data source) target)))
      (is (= 16 (getf request :width)))
      (is (= 32 (getf request :height)))
      (is (<= (length (getf request :data)) 4096)))))

(test a-request-image-passes-through-a-clean-source-no-larger-than-the-target
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "small.png"
                                   "-size" "16x8" "xc:green"
                                   "-define" "png:color-type=2"
                                   "-depth" "8" "-strip"))
           (ref (reference-for source "image/png" 16 8))
           (target (list :width 32 :height 16 :max-bytes 4096))
           (request (read-request-image-file
                     root (list :ref ref :data source) target)))
      (is (equalp source (getf request :data)))
      (is (equal "image/png" (getf request :media-type)))
      (is (= 16 (getf request :width)))
      (is (= 8 (getf request :height)))
      (is (string= (request-image-variant-id ref target)
                   (getf request :variant-id))))))

(test a-request-image-reencodes-a-dirty-source-without-enlarging-it
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "dirty.png"
                                   "-size" "64x32" "xc:red"
                                   "-set" "comment" "fixture-secret"))
           (ref (reference-for source "image/png" 64 32))
           (target (list :width 4096 :height 4096 :max-bytes 4096))
           (request (read-request-image-file
                     root (list :ref ref :data source) target))
           (data (getf request :data))
           (out-facts (detect-image data)))
      ;; The target covers the source, so the geometry must not enlarge it; the
      ;; metadata makes the source dirty, so it is re-encoded and stripped.
      (is (= 64 (getf request :width)))
      (is (= 32 (getf request :height)))
      (is (equal "image/jpeg" (getf request :media-type)))
      (is (<= (length data) 4096))
      (is (not (detected-image-carries-metadata out-facts))))))

(test a-request-image-keeps-a-transparent-source-alpha-in-webp
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "alpha.png"
                                   "-size" "16x16" "xc:none"
                                   "-fill" "rgba(255,0,0,1)"
                                   "-draw" "rectangle 0,0 7,15"
                                   "-define" "png:color-type=6"
                                   "-depth" "8" "-strip"))
           (ref (reference-for source "image/png" 16 16))
           (target (list :width 8 :height 8 :max-bytes 4096))
           (request (read-request-image-file
                     root (list :ref ref :data source) target))
           (out-facts (detect-image (getf request :data))))
      (is (equal "image/webp" (getf request :media-type)))
      (is (detected-image-has-alpha out-facts))
      (is (= 8 (getf request :width)))
      (is (= 8 (getf request :height))))))

(test a-request-image-keeps-the-readable-refusal-without-an-encoder
  (with-external-image-encoder
    (let* ((directory (make-scratch-dir))
           (root (attachment-root directory))
           (source (raster-fixture directory "dirty.png"
                                   "-size" "32x16" "xc:red"
                                   "-set" "comment" "fixture-secret"))
           (ref (reference-for source "image/png" 32 16))
           (target (list :width 16 :height 8 :max-bytes 4096)))
      (let ((*image-encoder-executable* nil))
        (let ((condition
                (local-signalled-condition
                 (lambda ()
                   (read-request-image-file
                    root (list :ref ref :data source) target)))))
          (is (eikonal.harness.native.attachment:is-attachment-error condition))
          (is (eq :attachment-write-failed (attachment-error-code condition)))
          (is (search "image encoder"
                      (eikonal.harness.native.attachment:attachment-error-message
                       condition))))))))
