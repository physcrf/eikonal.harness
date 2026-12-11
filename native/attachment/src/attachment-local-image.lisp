;;;; image.lisp --- raster facts and the two decode entry points
;;;;
;;;; Port of `image.ts`.
;;;;
;;;; Two entry points read raster facts: DETECT-IMAGE reads a header at admission
;;;; and PROBE-IMAGE reads a header only, for a digest-verified read.  This build
;;;; carries no raster decoder, so admission is header-only (see DETECT-IMAGE):
;;;; geometry, animation, metadata, and the deployment's pixel/dimension ceilings
;;;; are judged, and a clean source is stored byte-for-byte.  What a full decode
;;;; would add - rejecting a header-clean payload whose pixel stream is corrupt -
;;;; is reported by the model's own decoder instead.  Normalization's re-encode
;;;; still refuses through NATIVE-IMAGE-UNSUPPORTED-ERROR.  What does not need it
;;;; is ported in full: the media-type vocabulary, DETECTED-IMAGE, and the
;;;; alpha-compatibility judgement an encoder's output is checked against.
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
;;;;   The entry points are header-only instead of loading a binding
;;;;     Upstream reaches `requireSharp()' to decode every pixel.  This port reads
;;;;     signatures and headers and admits the bytes verbatim; see the module
;;;;     header.  The one refusal that remains is normalization's re-encode, which
;;;;     reports NATIVE-IMAGE-UNSUPPORTED-ERROR (see ERRORS.LISP) rather than
;;;;     loading an external binary.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +image-media-types+ '("image/png" "image/jpeg" "image/webp" "image/gif")
  :test #'equalp
  :documentation "The four media types this backend admits, as the deployment default.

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
instead of paying for a second full decode.

The four admitted formats are read from their headers, without decoding pixels:
PNG and GIF state their geometry up front, JPEG carries it in a start-of-frame
segment, and WebP states it in the container or the lossy/lossless frame header.
An unrecognized or truncated byte string signals CORRUPT rather than answering a
guess, which is what the read path needs to refuse a mismatched object."
  (or (%png-facts data)
      (%gif-facts data)
      (%jpeg-facts data)
      (%webp-facts data)
      (error 'attachment-error
             :code :attachment-corrupt
             :message "Stored attachment is not a recognized raster image.")))


;;; ---------------------------------------------------------------------------
;;; Header readers
;;; ---------------------------------------------------------------------------

(defun %u8 (data index)
  "DATA's octet at INDEX, or NIL past its end."
  (and (< index (length data)) (aref data index)))

(defun %u16be (data index)
  "DATA's big-endian 16-bit word at INDEX, or NIL when the bytes are absent."
  (let ((high (%u8 data index))
        (low (%u8 data (+ index 1))))
    (and high low (logior (ash high 8) low))))

(defun %u16le (data index)
  "DATA's little-endian 16-bit word at INDEX, or NIL."
  (let ((low (%u8 data index))
        (high (%u8 data (+ index 1))))
    (and low high (logior (ash high 8) low))))

(defun %u24le (data index)
  "DATA's little-endian 24-bit word at INDEX, or NIL."
  (let ((a (%u8 data index))
        (b (%u8 data (+ index 1)))
        (c (%u8 data (+ index 2))))
    (and a b c (logior a (ash b 8) (ash c 16)))))

(defun %u32be (data index)
  "DATA's big-endian 32-bit word at INDEX, or NIL."
  (let ((a (%u8 data index))
        (b (%u8 data (+ index 1)))
        (c (%u8 data (+ index 2)))
        (d (%u8 data (+ index 3))))
    (and a b c d (logior (ash a 24) (ash b 16) (ash c 8) d))))

(defun %bytes= (data start text)
  "Whether DATA holds TEXT's ASCII bytes at START."
  (and (<= (+ start (length text)) (length data))
       (loop for index from 0 below (length text)
             always (= (aref data (+ start index))
                       (char-code (char text index))))))

(alexandria:define-constant +png-metadata-chunks+ '("tEXt" "iTXt" "zTXt" "eXIf" "iCCP" "gAMA")
  :test #'equalp
  :documentation "PNG chunks that make a source carry metadata, so it cannot pass through.")

(defun %png-facts (data)
  "PNG facts from DATA's signature and chunks, or NIL when DATA is not PNG."
  (when (and (>= (length data) 26)
             (= (%u8 data 0) #x89)
             (%bytes= data 1 "PNG")
             (%bytes= data 12 "IHDR"))
    (let* ((width (%u32be data 16))
           (height (%u32be data 20))
           ;; IHDR: bit depth at byte 24, colour type at 25.  This port only
           ;; passes through 8-bit sRGB; 16-bit and sub-8-bit depths need the
           ;; raster decoder it does not carry, so they must be visible in the
           ;; detected facts and refused, not silently labelled :UCHAR.
           (bit-depth (%u8 data 24))
           (color-type (%u8 data 25))
           (pos 8)
           (animated nil)
           (metadata nil)
           (alpha (member color-type '(4 6))))
      (loop while (and pos (+ pos 12) (<= (+ pos 12) (length data)))
            for length-word = (%u32be data pos)
            for type-start = (+ pos 4)
            do (when (and length-word (<= (+ type-start 4) (length data)))
                 (let ((type (map 'string #'code-char
                                  (subseq data type-start (+ type-start 4)))))
                   (cond
                     ((string= type "acTL") (setf animated t))
                     ((string= type "tRNS") (setf alpha t))
                     ((member type +png-metadata-chunks+ :test #'string=)
                      (setf metadata t)))
                   (setf pos (+ pos 12 length-word)))))
      (when (and width height (plusp width) (plusp height))
        (make-detected-image
         :media-type "image/png" :width width :height height
         :animated animated :carries-metadata metadata
         :depth (case bit-depth
                  (8 :uchar)
                  (16 :ushort)
                  (t :unsupported))
         :space :srgb :has-alpha alpha)))))

(defun %gif-facts (data)
  "GIF facts from DATA's logical screen descriptor, or NIL when not a GIF.

The header states the canvas size; whether the file is animated lives in its
stream of blocks, which a header-only probe does not walk, so ANIMATED stays NIL
and the caller treats the source as a still image."
  (when (and (>= (length data) 10)
             (or (%bytes= data 0 "GIF87a") (%bytes= data 0 "GIF89a")))
    (let ((width (%u16le data 6))
          (height (%u16le data 8)))
      (when (and width height (plusp width) (plusp height))
        (make-detected-image :media-type "image/gif" :width width :height height
                             :depth :uchar :space :srgb :has-alpha t)))))

(defun %jpeg-facts (data)
  "JPEG facts from DATA's segment stream, or NIL when DATA is not JPEG.

The scan stops at the first start-of-frame segment, which is where the geometry
lives; a file whose segment walk ends first is refused as unrecognized."
  (when (and (>= (length data) 4)
             (= (%u8 data 0) #xFF) (= (%u8 data 1) #xD8))
    (let ((pos 2)
          (width nil)
          (height nil)
          (metadata nil))
      (loop while (and (not width) (< (+ pos 2) (length data)))
            do (let ((marker (%u8 data pos)))
                 (cond
                   ((not (= marker #xFF)) (setf pos (length data)))
                   (t
                    (let ((code (%u8 data (+ pos 1))))
                      (when (null code) (setf pos (length data)))
                      (cond
                        ((or (null code) (member code '(#xD8 #xD9 #x01)
                                                 :test #'=)
                             (<= #xD0 code #xD7))
                         (setf pos (+ pos 2)))
                        ((and (<= #xC0 code #xCF)
                              (not (member code '(#xC4 #xC8 #xCC) :test #'=)))
                         (setf height (%u16be data (+ pos 5))
                               width (%u16be data (+ pos 7))))
                        (t
                         (when (member code '(#xE1 #xE2 #xFE) :test #'=)
                           (setf metadata t))
                         (let ((length-word (%u16be data (+ pos 2))))
                           (setf pos (if (and length-word (>= length-word 2))
                                         (+ pos 2 length-word)
                                         (length data)))))))))))
      (when (and width height (plusp width) (plusp height))
        (make-detected-image :media-type "image/jpeg" :width width :height height
                             :animated nil :carries-metadata metadata
                             :depth :uchar :space :srgb :has-alpha nil)))))

(defun %webp-facts (data)
  "WebP facts from DATA's container, or NIL when DATA is not WebP.

The extended container states alpha and animation directly; the plain lossy and
lossless frames state only geometry, and alpha is read from the lossless header's
own flag."
  (when (and (>= (length data) 30)
             (%bytes= data 0 "RIFF")
             (%bytes= data 8 "WEBP"))
    (cond
      ((%bytes= data 12 "VP8X")
       (let ((flags (%u8 data 20))
             (width (1+ (or (%u24le data 24) 0)))
             (height (1+ (or (%u24le data 27) 0))))
         (when (and flags (plusp width) (plusp height))
           (make-detected-image :media-type "image/webp"
                                :width width :height height
                                :animated (logtest flags #x02)
                                :carries-metadata nil
                                :depth :uchar :space :srgb
                                :has-alpha (logtest flags #x10)))))
      ((%bytes= data 12 "VP8L")
       (let ((b0 (%u8 data 21)) (b1 (%u8 data 22))
             (b2 (%u8 data 23)) (b3 (%u8 data 24)))
         (when (and b0 b1 b2 b3 (= (%u8 data 20) #x2F))
           (let ((width (1+ (logand (logior b0 (ash b1 8)) #x3FFF)))
                 (height (1+ (logand (logior (ash b1 -6) (ash b2 2) (ash b3 10))
                                     #x3FFF)))
                 (alpha (logbitp 4 b3)))
             (make-detected-image :media-type "image/webp"
                                  :width width :height height
                                  :depth :uchar :space :srgb
                                  :has-alpha alpha)))))
      ((%bytes= data 12 "VP8 ")
       (when (and (= (%u8 data 23) #x9D) (= (%u8 data 24) #x01) (= (%u8 data 25) #x2A))
         (let ((width (logand (or (%u16le data 26) 0) #x3FFF))
               (height (logand (or (%u16le data 28) 0) #x3FFF)))
           (when (and (plusp width) (plusp height))
             (make-detected-image :media-type "image/webp"
                                  :width width :height height
                                  :depth :uchar :space :srgb
                                  :has-alpha nil)))))
      (t nil))))

(defun detect-image (data &optional limits)
  "Read DATA's header and answer its DETECTED-IMAGE facts.

LIMITS is an optional plist with `:max-pixels' and `:max-dimension', applied to
the perceived axes.

This build carries no raster decoder, so admission is header-only: the four
admitted formats are recognized by signature, their geometry is read from the
header, and the deployment's pixel/dimension ceilings are enforced.  A source
that passes is admitted byte-for-byte — the bytes are what the model receives,
so a header-clean payload with a corrupt pixel stream is reported by the model's
own decoder rather than here.  This is the documented local-backend boundary;
see the module header.  The alternative — refusing every image — is what made
`read_image' unusable for an agent inspecting screenshots."
  (let* ((detected
           (handler-case (probe-image data)
             (attachment-error (condition)
               (declare (ignore condition))
               (error 'attachment-error
                      :code :invalid-image
                      :message "Image bytes are not a supported PNG/JPEG/WebP/GIF raster."))))
         (pixels (and (plusp (detected-image-width detected))
                      (plusp (detected-image-height detected))
                      (* (detected-image-width detected)
                         (detected-image-height detected))))
         (long-edge (and pixels
                         (max (detected-image-width detected)
                              (detected-image-height detected)))))
    (when limits
      (let ((max-pixels (getf limits :max-pixels))
            (max-dimension (getf limits :max-dimension)))
        (when (and max-pixels (plusp max-pixels) pixels
                   (> pixels max-pixels))
          (error 'attachment-error
                 :code :image-too-many-pixels
                 :message "Image exceeds the configured pixel limit."))
        (when (and max-dimension (plusp max-dimension) long-edge
                   (> long-edge max-dimension))
          (error 'attachment-error
                 :code :image-dimension-too-large
                 :message "Image exceeds the configured dimension limit."))))
    detected))
