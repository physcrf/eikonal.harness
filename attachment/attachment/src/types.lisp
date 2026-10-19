;;;; types.lisp --- the durable and wire attachment vocabulary
;;;;
;;;; Port of `packages/attachment/attachment/src/types.ts'.  The original is
;;;; types only, re-exported from `index.ts'; a TypeScript interface has no
;;;; runtime presence, so each shape is a plist here and the readers below are
;;;; what a caller uses in place of the original's property read.  One reader is
;;;; named per member, the reading EIKONAL.HARNESS.FS.FS settled on.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   an image reference       (:attachment-id "sha256:…" :media-type "image/png"
;;;;                             :bytes 4000 :width 8 :height 8
;;;;                             [:name "x.png"]
;;;;                             [:original-dimensions (:width W :height H)])
;;;;   a file reference         (:attachment-id "sha256:…" :name "x.txt" :bytes 42)
;;;;   a base64 wire upload     (:media-type "image/png" :data "…" [:name "x.png"])
;;;;                            (:data "…" [:name "x.txt"])
;;;;   a commit request         (:data #(octets) [:media-type "…"] [:name "…"]
;;;;                             [:signal ABORT-SIGNAL])
;;;;   deployment limits        (:max-image-bytes N :max-images-per-message N
;;;;                             :max-message-image-bytes N :max-image-pixels N
;;;;                             :max-image-dimension N :media-types #("image/png" …))
;;;;   a request target         (:width N :height N :max-bytes N)
;;;;   a request image          (:variant-id "sha256:…" :attachment IMAGE-REF
;;;;                             :data #(octets) :media-type "image/png" :bytes N
;;;;                             :width N :height N :depth :uchar :space :srgb
;;;;                             :has-alpha BOOL)
;;;;   prompt content           (:type :text :text "…")
;;;;                            (:type :image :media-type "…" :data "…" [:name "…"])
;;;;                            (:type :file :attachment FILE-REF)
;;;;   stored image bytes       (:ref IMAGE-REF :data #(octets))
;;;;
;;;; Two conventions carry over from EIKONAL.HARNESS.UTIL.JSON.  A JSON array is a general
;;;; vector: `mediaTypes' is one, and a string is not an array.  A `Uint8Array'
;;;; is a `(unsigned-byte 8)' vector, written `#(octets)' above.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The two brand constructors are not ported
;;;;     `AttachmentId()' and `ImageVariantId()' are each `return value as T', so
;;;;     there is nothing to port and nothing to validate: an attachment id and a
;;;;     request-variant id are strings, the reading EIKONAL.HARNESS.IDENTITY.ANONYMOUS-USER-ID
;;;;     records for its own brand.
;;;;   `ImageMediaType' is a plain string
;;;;     The union of four literals has no runtime presence; a media type here is
;;;;     one of `"image/png"', `"image/jpeg"', `"image/webp"', or `"image/gif"',
;;;;     and the deployment's accepted set is the `mediaTypes' vector of its own
;;;;     limits.
;;;;   `depth' and `space' are the symbols :UCHAR and :SRGB
;;;;     They are single-value literal types upstream and interned keywords here,
;;;;     so a reader of a request image can compare with EQ.

(in-package #:eikonal.harness.attachment.attachment)

;;; ---------------------------------------------------------------------------
;;; The durable reference to one immutable normalized image
;;; ---------------------------------------------------------------------------

(defun image-attachment-ref-attachment-id (ref)
  "REF's opaque storage identifier; never a filesystem path or bearer URL."
  (getf ref :attachment-id))

(defun image-attachment-ref-media-type (ref)
  "REF's media type, one of the four verified from the stored bytes."
  (getf ref :media-type))

(defun image-attachment-ref-bytes (ref)
  "REF's exact encoded byte length."
  (getf ref :bytes))

(defun image-attachment-ref-width (ref)
  "REF's intrinsic encoded width in pixels."
  (getf ref :width))

(defun image-attachment-ref-height (ref)
  "REF's intrinsic encoded height in pixels."
  (getf ref :height))

(defun image-attachment-ref-name (ref)
  "REF's optional display name, stripped of local path information."
  (getf ref :name))

(defun image-attachment-ref-original-dimensions (ref)
  "REF's pre-normalization input dimensions as `(:width W :height H)', or NIL.

Present only when normalization reduced the image."
  (getf ref :original-dimensions))

;;; ---------------------------------------------------------------------------
;;; The durable reference to one verbatim stored file
;;; ---------------------------------------------------------------------------

(defun file-attachment-ref-attachment-id (ref)
  "REF's opaque content-addressed identifier; never a filesystem path or URL."
  (getf ref :attachment-id))

(defun file-attachment-ref-name (ref)
  "REF's sanitized display filename, also the stored object's leaf name."
  (getf ref :name))

(defun file-attachment-ref-bytes (ref)
  "REF's exact byte length."
  (getf ref :bytes))

;;; ---------------------------------------------------------------------------
;;; The base64 wire uploads
;;; ---------------------------------------------------------------------------

(defun encoded-file-attachment-data (file)
  "FILE's canonical base64 encoding of the file bytes."
  (getf file :data))

(defun encoded-file-attachment-name (file)
  "FILE's optional display name; never interpreted as a path."
  (getf file :name))

(defun encoded-image-attachment-media-type (image)
  "IMAGE's declared media type, verified against the decoded bytes during admission."
  (getf image :media-type))

(defun encoded-image-attachment-data (image)
  "IMAGE's canonical base64 encoding of the image bytes."
  (getf image :data))

(defun encoded-image-attachment-name (image)
  "IMAGE's optional display name; never interpreted as a path."
  (getf image :name))

;;; ---------------------------------------------------------------------------
;;; The commit requests
;;; ---------------------------------------------------------------------------

(defun save-file-attachment-data (input)
  "INPUT's exact file bytes."
  (getf input :data))

(defun save-file-attachment-name (input)
  "INPUT's optional display name; never interpreted as a path."
  (getf input :name))

(defun save-file-stream-attachment-data (input)
  "INPUT's ordered byte chunks as an iterable; a provider must not retain them all."
  (getf input :data))

(defun save-file-stream-attachment-signal (input)
  "INPUT's optional cancellation as a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL."
  (getf input :signal))

(defun save-file-stream-attachment-name (input)
  "INPUT's optional display name; never interpreted as a path."
  (getf input :name))

(defun save-image-attachment-data (input)
  "INPUT's encoded image bytes."
  (getf input :data))

(defun save-image-attachment-media-type (input)
  "INPUT's caller-declared media type, checked against the decoded bytes."
  (getf input :media-type))

(defun save-image-attachment-name (input)
  "INPUT's optional display name; never interpreted as a path."
  (getf input :name))

(defun stored-image-attachment-ref (stored)
  "STORED's verified normalized image reference."
  (getf stored :ref))

(defun stored-image-attachment-data (stored)
  "STORED's verified image bytes."
  (getf stored :data))

;;; ---------------------------------------------------------------------------
;;; Deployment limits and the request target
;;; ---------------------------------------------------------------------------

(defun image-attachment-limits-max-image-bytes (limits)
  "LIMITS' maximum encoded byte length of one image."
  (getf limits :max-image-bytes))

(defun image-attachment-limits-max-images-per-message (limits)
  "LIMITS' maximum image occurrences per message."
  (getf limits :max-images-per-message))

(defun image-attachment-limits-max-message-image-bytes (limits)
  "LIMITS' maximum aggregate image bytes per message."
  (getf limits :max-message-image-bytes))

(defun image-attachment-limits-max-image-pixels (limits)
  "LIMITS' maximum intrinsic width times height of one image."
  (getf limits :max-image-pixels))

(defun image-attachment-limits-max-image-dimension (limits)
  "LIMITS' maximum intrinsic width and maximum intrinsic height of one image."
  (getf limits :max-image-dimension))

(defun image-attachment-limits-media-types (limits)
  "LIMITS' accepted media types, as a general vector of strings."
  (getf limits :media-types))

(defun image-request-target-width (target)
  "TARGET's width in pixels; a target above the source keeps the source width."
  (getf target :width))

(defun image-request-target-height (target)
  "TARGET's height in pixels; a target above the source keeps the source height."
  (getf target :height))

(defun image-request-target-max-bytes (target)
  "TARGET's encoded-byte target before base64 expansion or Files API upload."
  (getf target :max-bytes))

;;; ---------------------------------------------------------------------------
;;; One derived request image
;;; ---------------------------------------------------------------------------

(defun request-image-attachment-variant-id (request)
  "REQUEST's cache and upload-index key over the attachment id, policy, and encoder."
  (getf request :variant-id))

(defun request-image-attachment-attachment (request)
  "REQUEST's durable normalized attachment it was derived from."
  (getf request :attachment))

(defun request-image-attachment-data (request)
  "REQUEST's encoded request bytes."
  (getf request :data))

(defun request-image-attachment-media-type (request)
  "REQUEST's encoded media type."
  (getf request :media-type))

(defun request-image-attachment-bytes (request)
  "REQUEST's encoded byte length."
  (getf request :bytes))

(defun request-image-attachment-width (request)
  "REQUEST's encoded width in pixels."
  (getf request :width))

(defun request-image-attachment-height (request)
  "REQUEST's encoded height in pixels."
  (getf request :height))

(defun request-image-attachment-depth (request)
  "REQUEST's provider-compatible sample depth, always :UCHAR."
  (getf request :depth))

(defun request-image-attachment-space (request)
  "REQUEST's provider-compatible color space, always :SRGB."
  (getf request :space))

(defun request-image-attachment-has-alpha (request)
  "Whether REQUEST's encoded version retains an alpha channel."
  (getf request :has-alpha))

;;; ---------------------------------------------------------------------------
;;; Prompt content, before and after admission
;;; ---------------------------------------------------------------------------

(defun prompt-content-part-type (part)
  "PART's discriminant: :TEXT or :IMAGE."
  (getf part :type))

(defun prompt-content-part-text (part)
  "The text a :TEXT PART carries."
  (getf part :text))

(defun prompt-content-part-media-type (part)
  "The declared media type an :IMAGE PART carries."
  (getf part :media-type))

(defun prompt-content-part-data (part)
  "The base64 image bytes an :IMAGE PART carries."
  (getf part :data))

(defun prompt-content-part-name (part)
  "The optional display name an :IMAGE PART carries; never a path."
  (getf part :name))

(defun attachment-admission-part-type (part)
  "PART's discriminant: :TEXT, :IMAGE, or :FILE."
  (getf part :type))

(defun attachment-admission-part-text (part)
  "The text a :TEXT PART carries."
  (getf part :text))

(defun attachment-admission-part-attachment (part)
  "The durable file reference a :FILE PART carries."
  (getf part :attachment))

(defun attachment-admission-part-media-type (part)
  "The declared media type an :IMAGE PART carries."
  (getf part :media-type))

(defun attachment-admission-part-data (part)
  "The base64 image bytes an :IMAGE PART carries."
  (getf part :data))

(defun attachment-admission-part-name (part)
  "The optional display name an :IMAGE PART carries; never a path."
  (getf part :name))

(defun admitted-prompt-content-part-type (part)
  "PART's discriminant: :TEXT, :IMAGE, or :FILE."
  (getf part :type))

(defun admitted-prompt-content-part-text (part)
  "The text a :TEXT PART carries."
  (getf part :text))

(defun admitted-prompt-content-part-attachment (part)
  "The durable reference an :IMAGE or :FILE PART carries."
  (getf part :attachment))
