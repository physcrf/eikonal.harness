;;;; content.lisp --- content-block structure helpers
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/content.ts).
;;;;
;;;; Two projections turn durable content into what a provider can receive: files
;;;; never reach a provider natively, so every occurrence becomes deterministic
;;;; handle text, and images are replaced by placeholder text on a route that
;;;; cannot carry them.  The rest is pricing, which answers how many of the
;;;; oldest image occurrences a route must still offload before a request fits.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   Sequences are general vectors
;;;;     `ContentBlock[]` and `Message[]` are `#(...)` here, which is how this
;;;;     port spells a JSON array; see EIKONAL.HARNESS.UTIL.VALUES.  The copy-on-write idiom
;;;;     is preserved, so a projection that changes nothing returns the vector it
;;;;     was given and a caller can compare with EQ.
;;;;
;;;;   The attachment store is a function
;;;;     `attachments.imageHostPath(ref)` is the only thing
;;;;     RESOLVE-IMAGE-ATTACHMENT-ACCESS asks of an AttachmentStore, so it takes
;;;;     that one operation instead of inventing a store protocol for a package
;;;;     this port does not have.
;;;;
;;;;   JSON quoting is written out
;;;;     `JSON.stringify` is applied to strings only here, to a display name and
;;;;     to a path, so QUOTED implements the string case of JSON escaping and
;;;;     nothing else.
;;;;
;;;;   Slice clamps, SUBSEQ does not
;;;;     `String.prototype.slice` answers a short string when the range runs past
;;;;     the end, which is how a digest shorter than eight characters still
;;;;     renders.  %SLICE clamps both bounds.
;;;;
;;;;   A media type that escaped its union reports through ASSERT-NEVER
;;;;     The original's `extension` switch ends in `assertNever`, so a media type
;;;;     outside the four reaches the shared unreachable-variant error.  That is
;;;;     what the test for a `image/tiff` reference pins, and it is what happens
;;;;     here.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; Small helpers
;;; ---------------------------------------------------------------------------

(defun %slice (string start end)
  "STRING's characters from START below END, clamped to its length.

The original's `slice` answers a shorter string rather than signalling when the
range runs past the end, which is what keeps a digest shorter than the eight
characters asked for rendering as itself."
  (subseq string (min start (length string)) (min end (length string))))

(defun %quoted (value)
  "VALUE as a JSON string literal, the string case of `JSON.stringify`.

Every call site quotes a string, so only that case is implemented: the two
mandatory escapes, the five short control escapes, and the \\uXXXX form for the
rest of C0."
  (with-output-to-string (stream)
    (write-char #\" stream)
    (loop for character across value
          do (case character
               (#\" (write-string "\\\"" stream))
               (#\\ (write-string "\\\\" stream))
               (#\Backspace (write-string "\\b" stream))
               (#\Page (write-string "\\f" stream))
               (#\Newline (write-string "\\n" stream))
               (#\Return (write-string "\\r" stream))
               (#\Tab (write-string "\\t" stream))
               (t (if (< (char-code character) #x20)
                      (format stream "\\u~4,'0x" (char-code character))
                      (write-char character stream)))))
    (write-char #\" stream)))

(defun %plist-set (plist key value)
  "PLIST with KEY bound to VALUE and every other entry left as it was.

The original writes `{...block, content}`; entry order is preserved here so a
printed block reads the same way before and after."
  (if (message-p plist)
      (%message-with-field plist key value)
      (loop for (entry-key entry-value) on plist by #'cddr
            append (if (eq entry-key key)
                       (list key value)
                       (list entry-key entry-value)))))

(defun %base64-length (bytes)
  "The base64 length of BYTES raw bytes, including padding."
  (* (ceiling bytes 3) 4))

(defun %digest-prefix (attachment-id)
  "The eight hexadecimal digits ATTACHMENT-ID carries after its `sha256:` prefix.

A shorter identifier answers its own tail rather than signalling, because the
slice clamps."
  (%slice (string attachment-id) 7 15))

;;; ---------------------------------------------------------------------------
;;; Image access text
;;; ---------------------------------------------------------------------------

(defun resolve-image-attachment-access (host-path-of map-host-path ref)
  "Resolve current execution-world access for one durable image REF.

HOST-PATH-OF maps REF to the provider's host object path, or NIL when the
provider exposes none.  MAP-HOST-PATH maps one absolute host path into the
current tool execution world, or NIL when that world has no mapping.  The result
is a plist carrying :READONLY-PATH, or NIL when either mapping is absent.

The consumer supplies the filesystem provider's mapping rather than making
attachment or LLM definitions depend on it."
  (let ((host-path (funcall host-path-of ref)))
    (when host-path
      (let ((readonly-path (funcall map-host-path host-path)))
        (when readonly-path
          (list :readonly-path readonly-path))))))

(defun image-attachment-access-readonly-path (access)
  "The absolute read-only path ACCESS names.

Callers must treat it as read-only; it addresses immutable normalized bytes."
  (getf access :readonly-path))

(defun %image-identity (ref)
  "How a model-facing text names REF.

A display name is quoted, because it is caller-supplied text that may hold
punctuation of its own; without one the storage identifier stands alone."
  (let ((name (attachment-ref-name ref))
        (id (attachment-ref-attachment-id ref)))
    (if (null name)
        (string id)
        (format nil "~a (~a)" (%quoted name) id))))

(defun %image-extension (media-type)
  "The writable-file extension MEDIA-TYPE maps to.

A media type outside the four the attachment vocabulary declares reports through
ASSERT-NEVER, which is the original's `assertNever` in the default branch."
  (cond ((string= media-type "image/png") ".png")
        ((string= media-type "image/jpeg") ".jpg")
        ((string= media-type "image/webp") ".webp")
        ((string= media-type "image/gif") ".gif")
        (t (eikonal.harness.util.values:assert-never media-type "image extension"))))

(defun %normalized-access-text (ref access)
  "What a model-facing text says about REF's normalized copy and ACCESS."
  (concatenate 'string
               " Normalized copy (read-only; may be resized or re-encoded): "
               (%quoted (image-attachment-access-readonly-path access))
               (format nil " (~ax~apx, ~a)."
                       (attachment-ref-width ref)
                       (attachment-ref-height ref)
                       (attachment-ref-media-type ref))
               " Source dimensions, format, and byte size may differ."
               " Copy to a writable path ending in "
               (%image-extension (attachment-ref-media-type ref))
               " before editing."))

(defun text-only-image-text (ref)
  "Stable text shown to a model that cannot accept the durable image REF.

The digest names which attachment was dropped, so a reader can correlate the
placeholder with the durable reference it stands for."
  (format nil "[image omitted because this model accepts text only; attachment sha256:~a]"
          (%digest-prefix (attachment-ref-attachment-id ref))))

(defun request-image-handle-text (ref version &optional access)
  "Stable model-facing handle for one exact request image.

REF is the occurrence's own durable reference, which is where the identity comes
from: request versions are prepared per attachment id, so one shared version may
serve occurrences whose display names differ.  VERSION is a plist carrying
:WIDTH and :HEIGHT, the exact request-image dimensions shown beside the text.
ACCESS is the path resolved for the current tool execution world, or NIL."
  (let ((preview (format nil "Image ~a; request preview ~ax~apx."
                         (%image-identity ref)
                         (getf version :width)
                         (getf version :height))))
    (if (null access)
        (concatenate 'string preview
                     " It may be resized or re-encoded; source dimensions, format,"
                     " and byte size may differ.")
        (concatenate 'string preview (%normalized-access-text ref access)))))

(defun offloaded-image-text (ref &optional access)
  "Stable per-image placeholder for a request-limit omission.

REF is the durable normalized attachment omitted from this request and ACCESS
the provider-resolved path for model tools, or NIL.  The text carries the
identity, the normalized metadata, and whatever recovery path is available."
  (let ((identity (format nil "image omitted to fit request image limits; ~a."
                          (%image-identity ref))))
    (if (null access)
        (concatenate 'string "[" identity
                     " No local normalized image path is available;"
                     " ask the user to attach it again if needed.]")
        (concatenate 'string "[" identity (%normalized-access-text ref access) "]"))))

;;; ---------------------------------------------------------------------------
;;; Walking and replacing
;;; ---------------------------------------------------------------------------

(defun content-has-image (content)
  "Whether CONTENT holds an image block at any tool-result depth.

This is the one recursive image walk every image policy shares, so a consumer
cannot silently diverge on nesting depth."
  (some (lambda (block)
          (or (eq (content-block-type block) :image)
              (and (eq (content-block-type block) :tool-result)
                   (content-has-image (content-block-content block)))))
        content))

(defun content-has-file (content)
  "Whether CONTENT holds a file block at any tool-result depth.

Reads current content on every call without retaining scan results, which is what
lets a caller that mutates a nested block between two calls observe the change."
  (loop for block across content
        thereis (or (eq (content-block-type block) :file)
                    (and (eq (content-block-type block) :tool-result)
                         (content-has-file (content-block-content block))))))

(defun file-handle-text (ref readonly-path)
  "Stable model-facing handle for the durable file reference REF.

READONLY-PATH is the execution-world path of the stored copy, or NIL when the
current environment cannot reach one.  This is the only representation a provider
ever receives for a file: the address of the verbatim stored copy and the
instruction to read it on demand."
  (let ((identity (format nil "File ~a (~a bytes, sha256:~a)"
                          (%quoted (attachment-ref-name ref))
                          (attachment-ref-bytes ref)
                          (%digest-prefix (attachment-ref-attachment-id ref)))))
    (if (null readonly-path)
        (concatenate 'string "[" identity
                     " was uploaded, but the current execution environment cannot"
                     " access a readable path. Report that limitation if its"
                     " contents are needed; do not claim to have read it.]")
        (concatenate 'string "[" identity
                     ": verbatim read-only copy saved at " (%quoted readonly-path)
                     ". Read that path with your file tools when its contents are"
                     " needed; copy it to a writable location before modifying it."
                     " When delegating file work, include this saved path in the"
                     " delegation prompt; only subagents sharing this execution"
                     " environment can read it.]"))))

(defun %replace-files-with-handles (blocks resolve-path)
  "BLOCKS with every file occurrence replaced by handle text.

RESOLVE-PATH maps one reference to its current execution-world read path.  The
result is BLOCKS itself when nothing changed, so a caller can compare with EQ and
skip the copy; otherwise it is a fresh vector whose untouched blocks are shared
with the input."
  (let ((changed nil)
        (result '()))
    (loop for block across blocks
          do (let ((next (cond ((eq (content-block-type block) :file)
                                (let ((ref (content-block-attachment block)))
                                  (list :type :text
                                        :text (file-handle-text ref (funcall resolve-path ref)))))
                               ((eq (content-block-type block) :tool-result)
                                (let ((content (content-block-content block)))
                                  (let ((replaced (%replace-files-with-handles content resolve-path)))
                                    (if (eq replaced content)
                                        block
                                        (%plist-set block :content replaced)))))
                               (t block))))
               (unless (eq next block)
                 (setf changed t))
               (push next result)))
    (if changed (coerce (nreverse result) 'vector) blocks)))

(defun project-files-to-text (messages resolve-path)
  "Project durable file history into deterministic handle text for every route.

Unlike images, no provider receives file blocks natively, so this projection is
unconditional in request assembly.  A history holding no file is returned as it
stands; otherwise each message is a shallow copy whose content was rewritten,
and a message that needed no rewrite keeps its identity."
  (if (some (lambda (message) (content-has-file (message-content message))) messages)
      (map 'vector
           (lambda (message)
             (let* ((content (message-content message))
                    (replaced (%replace-files-with-handles content resolve-path)))
               (if (eq replaced content) message (%plist-set message :content replaced))))
           messages)
      messages))

(defun %visit-image-blocks (content visit)
  "Call VISIT once per image occurrence of CONTENT, in order.

Nested tool-result content is visited in place, so the walk is depth-first and
message order is preserved."
  (loop for block across content
        do (cond ((eq (content-block-type block) :image) (funcall visit block))
                 ((eq (content-block-type block) :tool-result)
                  (%visit-image-blocks (content-block-content block) visit)))))

(defun %replace-offloaded-images (blocks placeholder)
  "BLOCKS with every offloaded image replaced by PLACEHOLDER of its reference.

The identity rule matches %REPLACE-FILES-WITH-HANDLES: BLOCKS itself when nothing
changed, a fresh vector otherwise."
  (let ((changed nil)
        (result '()))
    (loop for block across blocks
          do (let ((next (cond ((and (eq (content-block-type block) :image)
                                     (content-block-offloaded-p block))
                                (list :type :text
                                      :text (funcall placeholder (content-block-attachment block))))
                               ((eq (content-block-type block) :tool-result)
                                (let ((content (content-block-content block)))
                                  (let ((replaced (%replace-offloaded-images content placeholder)))
                                    (if (eq replaced content)
                                        block
                                        (%plist-set block :content replaced)))))
                               (t block))))
               (unless (eq next block)
                 (setf changed t))
               (push next result)))
    (if changed (coerce (nreverse result) 'vector) blocks)))

(defun project-offloaded-images (messages placeholder)
  "Project the surface's offloaded occurrences into deterministic text.

The offloaded set is a durable surface fact, so every route sends the same set;
only the placeholder text is route-owned.  PLACEHOLDER builds the model-visible
replacement for one offloaded attachment.  Every message is visited, and one that
needed no rewrite keeps its identity."
  (map 'vector
       (lambda (message)
         (let* ((content (message-content message))
                (replaced (%replace-offloaded-images content placeholder)))
           (if (eq replaced content) message (%plist-set message :content replaced))))
       messages))

(defun %replace-images-for-text-model (blocks)
  "BLOCKS with every image occurrence replaced for a text-only model."
  (let ((changed nil)
        (result '()))
    (loop for block across blocks
          do (let ((next (cond ((eq (content-block-type block) :image)
                                (list :type :text
                                      :text (text-only-image-text (content-block-attachment block))))
                               ((eq (content-block-type block) :tool-result)
                                (let ((content (content-block-content block)))
                                  (let ((replaced (%replace-images-for-text-model content)))
                                    (if (eq replaced content)
                                        block
                                        (%plist-set block :content replaced)))))
                               (t block))))
               (unless (eq next block)
                 (setf changed t))
               (push next result)))
    (if changed (coerce (nreverse result) 'vector) blocks)))

(defun project-images-for-text-model (messages)
  "Project durable image history into deterministic text for a text-only model.

A history holding no image is returned as it stands; otherwise every message is
visited and one that needed no rewrite keeps its identity."
  (if (some (lambda (message) (content-has-image (message-content message))) messages)
      (map 'vector
           (lambda (message)
             (let* ((content (message-content message))
                    (replaced (%replace-images-for-text-model content)))
               (if (eq replaced content) message (%plist-set message :content replaced))))
           messages)
      messages))

;;; ---------------------------------------------------------------------------
;;; Request-image budget
;;; ---------------------------------------------------------------------------

(defun %offloaded-image-prefix-count (lengths budget)
  "How many leading occurrences one route budget removes.

LENGTHS is the represented byte length of every retained occurrence, oldest
first.  The result depends only on those lengths, so every route names the count
the same way.  An absent budget leaves its axis unbounded; an absent quantum
removes the minimum."
  (let* ((total (reduce #'+ lengths :initial-value 0))
         (max-images (getf budget :max-images))
         (max-bytes (getf budget :max-bytes))
         (excess-count (if (null max-images) 0 (max 0 (- (length lengths) max-images))))
         (excess-bytes (if (null max-bytes) 0 (max 0 (- total max-bytes)))))
    (if (and (zerop excess-count) (zerop excess-bytes))
        0
        (let* ((count-quantum (or (getf budget :count-quantum) 1))
               (byte-quantum (or (getf budget :byte-quantum) 1))
               (remove-count (if (zerop excess-count)
                                 0
                                 (* (ceiling excess-count count-quantum) count-quantum)))
               (remove-bytes (if (zerop excess-bytes)
                                 0
                                 (* (ceiling excess-bytes byte-quantum) byte-quantum))))
          (loop with count = 0
                with removed-bytes = 0
                for image-bytes across lengths
                ;; A byte quantum of one is met by reaching the target; any
                ;; larger one has to cross it, because removing exactly the
                ;; excess would leave the request at the bound rather than
                ;; inside it.
                for byte-target-met = (or (zerop remove-bytes)
                                          (if (= byte-quantum 1)
                                              (>= removed-bytes remove-bytes)
                                              (> removed-bytes remove-bytes)))
                while (not (and (>= count remove-count) byte-target-met))
                do (incf removed-bytes image-bytes)
                   (incf count)
                finally (return count))))))

(defun required-image-offload (messages budget version-bytes)
  "How many more oldest occurrences a route must offload before MESSAGES fit.

MESSAGES is the derived request history carrying the surface's offloaded marks,
BUDGET the route representation, budgets, and removal quanta, and VERSION-BYTES
the exact request-version byte length of one retained occurrence.  Zero means the
request fits.  A route fails with :IMAGE-OFFLOAD-REQUIRED carrying this count
instead of offloading on its own."
  (let ((lengths '()))
    (loop for message across messages
          do (%visit-image-blocks
              (message-content message)
              (lambda (block)
                (unless (content-block-offloaded-p block)
                  (let ((bytes (funcall version-bytes block)))
                    (push (if (eq (getf budget :representation) :base64)
                              (%base64-length bytes)
                              bytes)
                          lengths))))))
    (%offloaded-image-prefix-count (coerce (nreverse lengths) 'vector) budget)))
