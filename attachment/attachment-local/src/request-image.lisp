;;;; request-image.lisp --- the deterministic identity of one request image
;;;;
;;;; Port of `request-image.ts`.
;;;;
;;;; A request image is a version of a stored image sized for one route; its
;;;; identity covers every transform input, so the same attachment and target
;;;; always name the same cache entry and upload index.  Building the identity is
;;;; pure string work and is ported in full — the digest is taken over the same
;;;; descriptor text upstream spells, so a variant id computed here equals the one
;;;; a JavaScript build computes.  Producing the bytes needs the native library and
;;;; refuses.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The cache read and write are not ported
;;;;     Upstream keeps verified variants under `<cache>/request-images/…' and
;;;;     revalidates a cached file by probing its header.  Every path into that
;;;;     cache either probes a raster or transforms one, so no cache entry can be
;;;;     created, validated, or trusted in this build; keeping the I/O without the
;;;;     probe would publish bytes nothing verified.
;;;;   The descriptor is a plist in the original's order
;;;;     `JSON.stringify' emits the fields in insertion order.  The port's
;;;;     JSON writer emits a plist's entries in order, so the descriptor is built
;;;;     with the same keys in the same sequence and the digest covers the same
;;;;     text — including the compact `[85,75,60]' array the ladder spells.
;;;;   A non-integer target member is refused by a condition
;;;;     `checkedInteger' throws `AttachmentError(…, \'INVALID_ATTACHMENT_REF\')';
;;;;     the message reproduces the original's sentence.

(in-package #:eikonal.harness.attachment.attachment-local)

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

(defun read-request-image-file (root attachment target &optional signal)
  "Generate or reuse one request image for ATTACHMENT at TARGET below ROOT.

The target is validated first, so an impossible target is refused on its own
terms; producing the bytes then needs the native library, which this build does
not carry."
  (declare (ignore root attachment))
  (throw-if-aborted signal)
  (validate-image-request-target target)
  (%native-image-unsupported "model-request image derivation"))
