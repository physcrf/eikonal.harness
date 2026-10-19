;;;; admission.lisp --- wire-form admission of base64-encoded uploads
;;;;
;;;; Port of `packages/attachment/attachment/src/admission.ts'.  Two entry
;;;; points every RPC endpoint that accepts a browser upload shares: each
;;;; enforces canonical base64 on the payload and delegates the commit to the
;;;; store.  This file also carries the two base-class members that delegate to
;;;; it — ATTACHMENT-STORE-ADMIT-PROMPT-CONTENT and
;;;; ATTACHMENT-STORE-ADMIT-ENCODED-FILE — because the class is defined in
;;;; INDEX.LISP, which loads first, so a method here may call the functions below
;;;; and the functions may call the store's generic functions without a
;;;; forward reference.  INDEX.LISP defines both generic functions and their
;;;; interface; only the methods live here.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Decode and re-encode, as the original does
;;;;     `Buffer.from(data, \'base64\')' is COSMOKIT:BINARY-FROM-BASE64, which —
;;;;     like Node — skips characters outside the alphabet and stops on a lone
;;;;     final sextet; the payload is canonical only when re-encoding the decoded
;;;;     bytes reproduces it exactly, which is the original's check.
;;;;   An image batch is a vector
;;;;     `images.map(saveInput)' is a general vector, which is how this port
;;;;     spells a JSON array; the store consumes it in order.
;;;;   A name is present or absent, never `undefined'
;;;;     `...name === undefined ? {} : { name }' is `(when name (list :name
;;;;     name))': the key is stated only when the caller supplied a name, so a
;;;;     store input has no `name' member at all when the upload had none.

(in-package #:eikonal.harness.attachment.attachment)

;;; ---------------------------------------------------------------------------
;;; Canonical base64
;;; ---------------------------------------------------------------------------

(defun %decode-canonical-base64 (data empty code)
  "Decode DATA, rejecting any non-canonical base64 form.

EMPTY is :REJECT when an empty payload is refused before decoding, as it is for an
image, and :ACCEPT when a zero-byte payload is legal, as it is for a file.  CODE
is :INVALID-IMAGE-BASE64 or :INVALID-FILE-BASE64, which selects the refusal text
and tags the ATTACHMENT-ERROR signalled."
  (let ((decoded (cosmokit:binary-from-base64 data)))
    (if (or (and (zerop (length data)) (eq empty :reject))
            (not (string= (cosmokit:binary-to-base64 decoded) data)))
        (%attachment-error
         (if (eq code :invalid-image-base64)
             "Image upload is not canonical base64."
             "File upload is not canonical base64.")
         code)
        decoded)))

(defun %save-input (image)
  "The store input for one decoded image upload.

IMAGE is an `EncodedImageAttachment' plist; its declared media type travels
unchanged and a display name is stated only when one was given."
  (let ((name (encoded-image-attachment-name image)))
    (append (list :data (%decode-canonical-base64
                         (encoded-image-attachment-data image)
                         :reject
                         :invalid-image-base64)
                  :media-type (encoded-image-attachment-media-type image))
            (when name (list :name name)))))

;;; ---------------------------------------------------------------------------
;;; The shared entry points
;;; ---------------------------------------------------------------------------

(defun admit-encoded-images (store images)
  "Admit one wire image batch.

IMAGES is a vector of `EncodedImageAttachment' plists in caller order.  Canonical
base64 is enforced on every member, and batch admission — count and
aggregate-byte limits, media-type and per-image validation, ordered commit — is
delegated to STORE's ATTACHMENT-STORE-SAVE-IMAGES.  Answers durable references in
the same order.  Signals an ATTACHMENT-ERROR on a non-canonical payload or a
refused batch."
  (attachment-store-save-images store (map 'vector #'%save-input images)))

(defun admit-encoded-file (store file)
  "Admit one wire file upload.

FILE is an `EncodedFileAttachment' plist.  Canonical base64 is enforced (an empty
file is a valid zero-byte payload), and the verbatim commit is delegated to
STORE's ATTACHMENT-STORE-SAVE-FILE.  Answers the durable content-addressed file
reference.  Signals an ATTACHMENT-ERROR on a non-canonical payload or a storage
failure."
  (let ((name (encoded-file-attachment-name file)))
    (attachment-store-save-file
     store
     (append (list :data (%decode-canonical-base64
                          (encoded-file-attachment-data file)
                          :accept
                          :invalid-file-base64))
             (when name (list :name name))))))

;;; ---------------------------------------------------------------------------
;;; The base-class methods that delegate here
;;; ---------------------------------------------------------------------------

(defun %pass-through-admission-part (part)
  "Admit one non-image PART unchanged, as a fresh admitted part.

A `:text' part keeps its text and a `:file' part keeps its durable reference; the
original rebuilds each one rather than passing the input object through."
  (if (eq (attachment-admission-part-type part) :text)
      (list :type :text :text (attachment-admission-part-text part))
      (list :type :file :attachment (attachment-admission-part-attachment part))))

(defmethod attachment-store-admit-encoded-file ((store attachment-store) input)
  (admit-encoded-file store input))

(defmethod attachment-store-admit-prompt-content ((store attachment-store) content)
  (if (every (lambda (part)
               (not (eq (attachment-admission-part-type part) :image)))
             content)
      ;; No image part: nothing reaches image storage, and every part passes
      ;; through as a fresh admitted part.
      (map 'vector #'%pass-through-admission-part content)
      (let ((refs (admit-encoded-images
                   store
                   (remove-if-not (lambda (part)
                                    (eq (attachment-admission-part-type part) :image))
                                  content)))
            (next 0))
        (map 'vector
             (lambda (part)
               (case (attachment-admission-part-type part)
                 (:text (list :type :text
                              :text (attachment-admission-part-text part)))
                 (:file (list :type :file
                              :attachment
                              (attachment-admission-part-attachment part)))
                 (t (prog1 (list :type :image :attachment (aref refs next))
                      (incf next)))))
             content))))
