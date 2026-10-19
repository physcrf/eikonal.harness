;;;; normalization.lisp --- the provider-independent normalized image
;;;;
;;;; Port of `normalization.ts`.
;;;;
;;;; Normalization decides whether an admitted source can pass through
;;;; byte-identically and, when it cannot, re-encodes it as a single-frame 8-bit
;;;; sRGB image at a bounded size.  Only the first half is possible here: the
;;;; pass-through judgement is pure and is ported in full, while the re-encode
;;;; needs the native library and refuses.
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
;;;;   The re-encode refuses rather than loading a binding
;;;;     Upstream's catch maps a native failure to `ATTACHMENT_WRITE_FAILED' with
;;;;     a sentence naming the source depth and format.  This build reports
;;;;     NATIVE-IMAGE-UNSUPPORTED-ERROR, whose code is the same
;;;;     `:attachment-write-failed'; the source-describing sentence would name a
;;;;     depth this build never measured.

(in-package #:eikonal.harness.attachment.attachment-local)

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
This is the judgement the native re-encode acts on, kept where it can be read and
tested although the pipeline it feeds cannot run in this build."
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

(defun normalize-image (data detected policy)
  "The provider-independent normalized form of DATA, whose facts are DETECTED.

Answers a plist `(:data … :media-type … :width … :height …)'.  A source that
already satisfies POLICY passes through byte-identically; anything else has to be
re-encoded, which this build cannot do."
  (if (can-pass-through-normalization detected (length data) policy)
      (list :data data
            :media-type (detected-image-media-type detected)
            :width (detected-image-width detected)
            :height (detected-image-height detected))
      ;; Re-encoding is the half that needs the native library; INITIAL-
      ;; DIMENSIONS above is the judgement it would act on.
      (%native-image-unsupported "image normalization")))
