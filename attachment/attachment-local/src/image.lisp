;;;; image.lisp --- raster facts and the two decode entry points
;;;;
;;;; Port of `image.ts`.
;;;;
;;;; Two entry points read raster facts: DETECT-IMAGE fully decodes at admission
;;;; and PROBE-IMAGE reads a header only, for a digest-verified read.  Both need
;;;; the native image library, which this build does not carry, so both refuse
;;;; through NATIVE-IMAGE-UNSUPPORTED-ERROR.  What does not need it is ported in
;;;; full: the media-type vocabulary, DETECTED-IMAGE, and the alpha-compatibility
;;;; judgement an encoder's output is checked against.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `depth' and `space' are keywords
;;;;     They are single-value literal types upstream (`'uchar'', `'srgb'').
;;;;     EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT already settles that a request image's `depth'
;;;;     and `space' are the keywords :UCHAR and :SRGB, so the raster facts this
;;;;     module reports use the same spelling and compare with EQ.
;;;;   `undefined' alpha is a third state
;;;;     `encodedAlphaIsCompatible' distinguishes an unspecified source alpha from
;;;;     a false one.  NIL here is JSON false, so the unspecified state is
;;;;     :UNSPECIFIED, which is what the one caller passes for a GIF source.
;;;;   The two decode entry points refuse instead of loading a binding
;;;;     Upstream reaches `requireSharp()' and lets the loader's failure surface
;;;;     inside its own catch.  See ERRORS.LISP for the class and code this port
;;;;     reports instead, and the module header for why no external binary is
;;;;     introduced.

(in-package #:eikonal.harness.attachment.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +image-media-types+ '("image/png" "image/jpeg" "image/webp" "image/gif")
  "The four media types this backend admits, as the deployment default.

A list rather than a vector because the service freezes the accepted set as a
vector in the limits it publishes; a caller that wants the shape a JSON array is
spelled with reads the limits.")

(defstruct (detected-image
            (:constructor make-detected-image
                (&key media-type width height animated carries-metadata depth space has-alpha)))
  "Decoded facts about one supported raster.

WIDTH and HEIGHT are the perceived axes, EXIF orientation already applied.
CARRIES-METADATA is whether the bytes hold descriptive metadata, a colour profile,
or an orientation; DEPTH and SPACE are :UCHAR and :SRGB for a normalized image; and
HAS-ALPHA is whether the decoded pixels carry an alpha channel."
  (media-type nil :type (or null string))
  (width 0 :type (integer 0))
  (height 0 :type (integer 0))
  (animated nil)
  (carries-metadata nil)
  (depth nil)
  (space nil)
  (has-alpha nil))

(defun encoded-alpha-is-compatible (source-has-alpha output)
  "Whether OUTPUT's alpha metadata is compatible with the source.

SOURCE-HAS-ALPHA is T, NIL, or :UNSPECIFIED.  The native encoder may omit an
all-opaque alpha plane from WebP output, so a WebP output that dropped alpha is
compatible with an alpha source; every other addition or removal is not."
  (or (eq source-has-alpha :unspecified)
      (eq (detected-image-has-alpha output) source-has-alpha)
      (and source-has-alpha
           (not (detected-image-has-alpha output))
           (string= "image/webp" (detected-image-media-type output)))))

;;; ---------------------------------------------------------------------------
;;; The two decode entry points
;;; ---------------------------------------------------------------------------

(defun probe-image (data)
  "Read DATA's header and answer its DETECTED-IMAGE facts.

A digest-verified read uses this: admission already proved these exact bytes
decode completely, so the read path re-derives only the reference's header fields
instead of paying for a second full decode.  This build cannot read a header
without the native library."
  (declare (ignore data))
  (%native-image-unsupported "image metadata probing"))

(defun detect-image (data &optional limits)
  "Fully decode DATA and answer its DETECTED-IMAGE facts.

LIMITS is an optional plist with `:max-pixels' and `:max-dimension', applied to
the perceived axes after decoding.  This build cannot decode a raster."
  (declare (ignore data limits))
  (%native-image-unsupported "image decoding"))
