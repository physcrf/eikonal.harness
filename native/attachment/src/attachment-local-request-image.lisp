;;;; request-image.lisp --- the deterministic identity of one request image
;;;;
;;;; Port of `request-image.ts`.
;;;;
;;;; A request image is a version of a stored image sized for one route; its
;;;; identity covers every transform input, so the same attachment and target
;;;; always name the same cache entry and upload index.  Building the identity is
;;;; pure string work and is ported in full — the digest is taken over the same
;;;; descriptor text upstream spells, so a variant id computed here equals the one
;;;; a JavaScript build computes.  Producing the bytes resizes and re-encodes
;;;; through the bounded external encoder in ENCODER.LISP, and the result is
;;;; verified with the existing header detector before it is answered.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The cache read and write are not ported
;;;;     Upstream keeps verified variants under `<cache>/request-images/…' and
;;;;     revalidates a cached file by probing its header.  This slice derives and
;;;;     verifies a variant on every call instead; the deterministic variant
;;;;     identity is still computed exactly as upstream does, so an added cache
;;;;     can key on the same id later.
;;;;   The descriptor is a plist in the original's order
;;;;     `JSON.stringify' emits the fields in insertion order.  The port's
;;;;     JSON writer emits a plist's entries in order, so the descriptor is built
;;;;     with the same keys in the same sequence and the digest covers the same
;;;;     text — including the compact `[85,75,60]' array the ladder spells.
;;;;   A non-integer target member is refused by a condition
;;;;     `checkedInteger' throws `AttachmentError(…, \'INVALID_ATTACHMENT_REF\')';
;;;;     the message reproduces the original's sentence.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The transform version
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +request-image-transform-version+ "request-image-v6"
  :test #'equalp
  :documentation "The transform version included in every cache and upload-index identity.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string, and SBCL
compares a redefined constant by EQL while two equal strings never are.")

;;; ---------------------------------------------------------------------------
;;; The target
;;; ---------------------------------------------------------------------------

(defconstant +max-safe-integer+ 9007199254740991
  "The largest integer JavaScript represents exactly.

Upstream's `checkedInteger' asks `Number.isSafeInteger', so a larger value is
refused there and would be accepted by a positive-integer test alone.")

(defun %checked-integer (value name)
  "VALUE as a positive safe integer, or an ATTACHMENT-ERROR naming NAME."
  (unless (and (integerp value) (plusp value) (<= value +max-safe-integer+))
    (error 'attachment-error
           :code :invalid-attachment-ref
           :message (format nil "~a must be a positive integer." name)))
  value)

(defun validate-image-request-target (target)
  "Refuse TARGET unless every member is a positive integer.

TARGET is an `ImageRequestTarget' plist: `:width', `:height', and `:max-bytes'."
  (%checked-integer (image-request-target-width target) "Image request width")
  (%checked-integer (image-request-target-height target) "Image request height")
  (%checked-integer (image-request-target-max-bytes target) "Image request maxBytes")
  (values))

;;; ---------------------------------------------------------------------------
;;; The variant identity
;;; ---------------------------------------------------------------------------

(defun %request-descriptor (attachment target)
  "The descriptor text's value for ATTACHMENT and TARGET.

The keys and their order are the original's, because the digest is taken over the
text: the transform version, the attachment id, the two target dimensions, the
byte budget, and the encoding plan — the two quality ladders, the WebP effort, the
codec order, and the colour space."
  (list "transformVersion" +request-image-transform-version+
        "attachmentId" (image-attachment-ref-attachment-id attachment)
        "targetWidth" (image-request-target-width target)
        "targetHeight" (image-request-target-height target)
        "encodedByteBudget" (image-request-target-max-bytes target)
        "encoding" (list "webpQualities" +image-encoding-qualities+
                         "webpEffort" +webp-encoding-effort+
                         "jpegQualities" +image-encoding-qualities+
                         "order" #("alpha:webp" "opaque:jpeg")
                         "colourspace" "srgb")))

(defun request-image-variant-id (attachment target)
  "The complete deterministic identity of ATTACHMENT at TARGET.

Answers a `sha256:…' string over the descriptor's UTF-8 bytes, which is the
branded ImageVariantId upstream returns."
  (format nil "sha256:~a"
          (sha256-hex (sb-ext:string-to-octets
                       (json-stringify (%request-descriptor attachment target))
                       :external-format :utf-8))))

;;; ---------------------------------------------------------------------------
;;; Producing the bytes
;;; ---------------------------------------------------------------------------

(defun %pass-through-request-image-p (attachment target facts)
  "Whether the stored bytes can be a request image unchanged.

This is upstream's condition plus the clean-facts check this port already
enforced.  A request image passes through only when the order asks for at least the
source's dimensions, the bytes already fit the route's byte target, and the
source is a clean still PNG/JPEG/WebP whose probe matches the reference's media
type.  A source larger than the target is never passed through; it is resized."
  (let* ((ref (getf attachment :ref))
         (data (getf attachment :data))
         (target-width (image-request-target-width target))
         (target-height (image-request-target-height target)))
    (and (member (detected-image-media-type facts)
                 '("image/png" "image/jpeg" "image/webp")
                 :test #'string=)
         (not (detected-image-animated facts))
         (not (detected-image-carries-metadata facts))
         (eq (detected-image-depth facts) :uchar)
         (eq (detected-image-space facts) :srgb)
         (<= (detected-image-width facts) target-width)
         (<= (detected-image-height facts) target-height)
         (<= (length data) (image-request-target-max-bytes target))
         (string= (detected-image-media-type facts)
                  (image-attachment-ref-media-type ref)))))

(defun %pass-through-request-image (attachment target facts)
  (let* ((ref (getf attachment :ref))
         (data (getf attachment :data)))
    (list :variant-id (request-image-variant-id ref target)
          :attachment ref
          :data data
          :media-type (detected-image-media-type facts)
          :bytes (length data)
          :width (detected-image-width facts)
          :height (detected-image-height facts)
          :depth (detected-image-depth facts)
          :space (detected-image-space facts)
          :has-alpha (detected-image-has-alpha facts))))

(defun %request-image-geometry (facts target)
  "Resize by the source long edge only, as upstream's request pipeline does.

A landscape or square source constrains the target width; a portrait source
constrains the target height.  Both are shrink-only, so the short edge follows
the aspect ratio and a target above the source never enlarges it."
  (if (>= (detected-image-width facts) (detected-image-height facts))
      (format nil "~d>" (image-request-target-width target))
      (format nil "x~d>" (image-request-target-height target))))

(defun %verify-request-image (image expected-alpha)
  "Verify IMAGE is a canonical request variant; answer it with decoded alpha.

IMAGE is the encoder's candidate plist.  The existing header detector must see
the same media type and geometry, 8-bit sRGB, and an alpha plane compatible with
the source; the answer carries the detector's HAS-ALPHA fact."
  (let ((detected
          (handler-case (probe-image (getf image :data))
            (attachment-error ()
              (error 'attachment-error
                     :code :attachment-write-failed
                     :message
                     "Encoded model-request image does not match its verified 8-bit sRGB metadata.")))))
    (unless (and (eq (detected-image-depth detected) :uchar)
                 (eq (detected-image-space detected) :srgb)
                 (= (detected-image-width detected) (getf image :width))
                 (= (detected-image-height detected) (getf image :height))
                 (string= (detected-image-media-type detected)
                          (getf image :media-type))
                 (encoded-alpha-is-compatible expected-alpha detected))
      (error 'attachment-error
             :code :attachment-write-failed
             :message
             "Encoded model-request image does not match its verified 8-bit sRGB metadata."))
    (list :data (getf image :data)
          :media-type (detected-image-media-type detected)
          :width (detected-image-width detected)
          :height (detected-image-height detected)
          :has-alpha (detected-image-has-alpha detected))))

(defun %encode-request-image (attachment target source)
  "Resize and re-encode ATTACHMENT into one request image at TARGET."
  (let* ((ref (getf attachment :ref))
         (data (getf attachment :data))
         (source-has-alpha (detected-image-has-alpha source)))
    ;; A machine with no encoder keeps the store's model-readable refusal path.
    (%require-image-encoder "model-request image derivation")
    (handler-case
        (let* ((chosen (encode-image-with-ladder
                        data
                        (%request-image-geometry source target)
                        source-has-alpha
                        (image-request-target-max-bytes target)))
               (verified (%verify-request-image chosen source-has-alpha)))
          (list :variant-id (request-image-variant-id ref target)
                :attachment ref
                :data (getf verified :data)
                :media-type (getf verified :media-type)
                :bytes (length (getf verified :data))
                :width (getf verified :width)
                :height (getf verified :height)
                :depth :uchar
                :space :srgb
                :has-alpha (getf verified :has-alpha)))
      (native-image-unsupported-error (condition)
        (error condition))
      (attachment-error (condition)
        (error condition))
      (error ()
        (error 'attachment-error
               :code :attachment-write-failed
               :message "The image could not be converted into a model request image.")))))

(defun read-request-image-file (root attachment target &optional signal)
  "Generate or reuse one request image for ATTACHMENT at TARGET below ROOT.

The target is validated first.  A clean still image that already fits the target
dimensions and byte budget is passed through unchanged; anything larger or
dirtier is resized by the source long edge and re-encoded through the external
encoder."
  (declare (ignore root))
  (throw-if-aborted signal)
  (validate-image-request-target target)
  (let* ((data (getf attachment :data))
         (facts (probe-image data)))
    (if (%pass-through-request-image-p attachment target facts)
        (%pass-through-request-image attachment target facts)
        (%encode-request-image attachment target facts))))
