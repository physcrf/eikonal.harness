;;;; normalization.lisp --- the provider-independent normalized image
;;;;
;;;; Port of `normalization.ts`.
;;;;
;;;; Normalization decides whether an admitted source can pass through
;;;; byte-identically and, when it cannot, re-encodes it as a single-frame 8-bit
;;;; sRGB image at a bounded size.  The pass-through judgement is pure; the
;;;; re-encode goes through the bounded ImageMagick child process in
;;;; ENCODER.LISP, and its output is verified with the same header detector
;;;; admission trusts.  When no encoder executable is installed the old readable
;;;; refusal is preserved.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A policy is a structure
;;;;     `NormalizationPolicy' is a readonly object upstream; here it is a
;;;;     structure whose readers the service and a caller share, so the two
;;;;     numbers and the byte target cannot drift between the fields and a plist
;;;;     key.
;;;;   The normalized image is a plist
;;;;     `{ data, mediaType, width, height }' crosses only between this file and
;;;;     STORE.LISP, so it is the port's ordinary plist shape.
;;;;   A missing encoder is separate from a failed encode
;;;;     Upstream's catch maps a native failure to `ATTACHMENT_WRITE_FAILED' with
;;;;     a sentence naming the source depth and format.  A failed ImageMagick
;;;;     run is mapped the same way.  A machine with no encoder at all keeps the
;;;;     older NATIVE-IMAGE-UNSUPPORTED-ERROR, whose code is the same
;;;;     `:attachment-write-failed', so the store can still answer its readable
;;;;     "convert it and retry" refusal instead of claiming the bytes were
;;;;     malformed.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The policy
;;; ---------------------------------------------------------------------------

(defstruct (normalization-policy
            (:constructor make-normalization-policy (max-pixels max-dimension max-bytes)))
  "The deployment-resolved shape of the persisted normalized image.

MAX-PIXELS is the total-pixel budget a larger source is downscaled into;
MAX-DIMENSION the long-edge cap applied after that budget; and MAX-BYTES the
encoded-byte target of the quality ladder, where the smallest ladder output is
kept when no quality fits."
  (max-pixels 1 :type (integer 1))
  (max-dimension 1 :type (integer 1))
  (max-bytes 1 :type (integer 1)))

;;; ---------------------------------------------------------------------------
;;; The pass-through judgement
;;; ---------------------------------------------------------------------------

(defun can-pass-through-normalization (detected bytes policy)
  "Whether already-decoded DETECTED of BYTES encoded length satisfies POLICY.

A source passes through only when it is already clean: a single-frame, 8-bit sRGB
raster without retained metadata, inside the byte target, the total-pixel budget,
and the long-edge cap.  GIF never passes through, because its frames and palette
are not the canonical form."
  (and (not (string= "image/gif" (detected-image-media-type detected)))
       (not (detected-image-animated detected))
       (not (detected-image-carries-metadata detected))
       (eq (detected-image-depth detected) :uchar)
       (eq (detected-image-space detected) :srgb)
       (<= bytes (normalization-policy-max-bytes policy))
       (<= (* (detected-image-width detected) (detected-image-height detected))
           (normalization-policy-max-pixels policy))
       (<= (max (detected-image-width detected) (detected-image-height detected))
           (normalization-policy-max-dimension policy))))

(defun initial-dimensions (detected policy)
  "The target dimensions DETECTED is normalized to under POLICY.

The total-pixel budget scales the source proportionally; the long-edge cap then
bounds an extreme aspect ratio.  Answers a plist with `:width' and `:height'.
This is the judgement the re-encode acts on, kept where it can be read and
tested."
  (let* ((budgeted (request-image-dimensions (detected-image-width detected)
                                             (detected-image-height detected)
                                             (normalization-policy-max-pixels policy)))
         (long-edge (max (getf budgeted :width) (getf budgeted :height))))
    (if (<= long-edge (normalization-policy-max-dimension policy))
        budgeted
        ;; Double floats, because the original computes this scale and product in
        ;; IEEE doubles; an exact rational here floors differently at the integer
        ;; boundary (22x10 at a long-edge cap of 15 is 15 here and 14 upstream).
        (let ((scale (/ (float (normalization-policy-max-dimension policy) 1d0)
                        (float long-edge 1d0))))
          (list :width (max 1 (floor (* (float (getf budgeted :width) 1d0) scale)))
                :height (max 1 (floor (* (float (getf budgeted :height) 1d0) scale))))))))

;;; ---------------------------------------------------------------------------
;;; Normalizing
;;; ---------------------------------------------------------------------------

(defun %normalized-source-description (detected)
  "The source description upstream's re-encode failure sentence names."
  (let* ((type (detected-image-media-type detected))
         (depth (detected-image-depth detected))
         (depth-name (if (keywordp depth)
                         (string-downcase (symbol-name depth))
                         (format nil "~a" depth))))
    (if (and (string= type "image/png") (not (eq depth :uchar)))
        (format nil "~a PNG"
                (if (eq depth :ushort) "16-bit" depth-name))
        (format nil "~a ~a"
                depth-name
                (string-upcase (subseq type (length "image/")))))))

(defun %verify-normalized-image (image expected-alpha)
  "Verify IMAGE is the canonical normalized form; answer it unchanged.

The check runs the existing header detector over the encoded bytes, so a codec
that silently changes format, geometry, metadata, depth, colour space, or alpha
is refused with the same readable failure code as a failed encode."
  (let ((detected
          (handler-case (probe-image (getf image :data))
            (attachment-error ()
              (error 'attachment-error
                     :code :attachment-write-failed
                     :message
                     "Image normalization did not produce a single-frame 8-bit sRGB image with matching metadata.")))))
    (unless (and (string= (detected-image-media-type detected)
                          (getf image :media-type))
                 (= (detected-image-width detected) (getf image :width))
                 (= (detected-image-height detected) (getf image :height))
                 (not (detected-image-animated detected))
                 (not (detected-image-carries-metadata detected))
                 (eq (detected-image-depth detected) :uchar)
                 (eq (detected-image-space detected) :srgb)
                 (encoded-alpha-is-compatible expected-alpha detected))
      (error 'attachment-error
             :code :attachment-write-failed
             :message
             "Image normalization did not produce a single-frame 8-bit sRGB image with matching metadata."))
    image))

(defun normalize-image (data detected policy)
  "The provider-independent normalized form of DATA, whose facts are DETECTED.

Answers a plist `(:data … :media-type … :width … :height …)'.  A source that
already satisfies POLICY passes through byte-identically; anything else has to be
re-encoded through the external encoder.  The encoded bytes are verified before
they are answered, and a missing encoder keeps the old readable refusal."
  (if (can-pass-through-normalization detected (length data) policy)
      (list :data data
            :media-type (detected-image-media-type detected)
            :width (detected-image-width detected)
            :height (detected-image-height detected))
      (progn
        ;; A machine with no encoder has not failed to encode anything; it keeps
        ;; the store's model-readable refusal rather than a decode error.
        (%require-image-encoder "image normalization")
        (handler-case
            (let* ((target (initial-dimensions detected policy))
                   (geometry (%encoder-geometry (getf target :width)
                                                (getf target :height)))
                   (source-has-alpha (detected-image-has-alpha detected))
                   (chosen (encode-image-with-ladder
                            data geometry source-has-alpha
                            (normalization-policy-max-bytes policy)))
                   ;; Upstream marks a GIF source's alpha as unspecified: a GIF
                   ;; palette may omit an all-opaque alpha plane.
                   (expected-alpha
                     (if (string= "image/gif" (detected-image-media-type detected))
                         :unspecified
                         source-has-alpha)))
              (%verify-normalized-image chosen expected-alpha))
          (native-image-unsupported-error (condition)
            (error condition))
          (attachment-error (condition)
            (error condition))
          (error ()
            (error 'attachment-error
                   :code :attachment-write-failed
                   :message
                   (format nil "The ~a could not be converted to the normalized 8-bit sRGB form."
                           (%normalized-source-description detected))))))))
