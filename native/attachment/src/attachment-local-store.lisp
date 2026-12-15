;;;; store.lisp --- content-addressed immutable publication
;;;;
;;;; Port of `store.ts`.
;;;;
;;;; One versioned tree below the harness home holds immutable objects: a staged
;;;; write in `<root>/tmp`, an fsync of the staged file, a hard link into the
;;;; digest-derived target, digest-verified deduplication when the target already
;;;; exists, a read-only mode on the published object, and directory fsyncs from
;;;; the target's parent up to (excluding) the root before any reference may reach
;;;; a session checkpoint.  Every part of that protocol is filesystem work and is
;;;; ported in full, as are the path derivations and the prepared-object commit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   SHA-256 is this port's own
;;;;     `node:crypto''s `createHash' has no counterpart here; see SHA256.LISP.
;;;;     A staged object is hashed chunk by chunk through the streaming state, and
;;;;     a deduplicated target is re-hashed by reading it back, exactly as
;;;;     upstream's `digestFile' does.
;;;;   An absent home directory is decided by the filesystem
;;;;     The original tests `error.code === 'ENOENT''.  Here a read is retried as
;;;;     absent only when the file is not there, so a permission refusal or a
;;;;     directory in the object's place surfaces as the failure it is.
;;;;   A chunk sequence is a vector of octet vectors
;;;;     Upstream streams an `AsyncIterable<Uint8Array>'.  A synchronous port has
;;;;     no async iteration, so a caller hands over the chunks it has and the
;;;;     staging loop walks them in order; the object is still never collected,
;;;;     because each chunk is written and folded into the digest before the next
;;;;     is read.
;;;;   The image half admits by header and normalizes externally
;;;;     PREPARE-IMAGE-FILE keeps the byte-limit check — a caller-correctable
;;;;     `:image-too-large' — and then reads the header (DETECT-IMAGE), checks the
;;;;     deployment ceilings, and passes a clean source through byte-for-byte; a
;;;;     source that needs re-encoding goes through NORMALIZE-IMAGE's bounded
;;;;     external encoder.  READING a stored image verifies its digest and
;;;;     re-derives the same header facts, so the reference's media type and
;;;;     dimensions are checked as upstream does.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; Identifiers and paths
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +digest-hex-length+ 64
  :test #'equalp
  :documentation "Hex digits in one SHA-256 digest.")

(defun %digest-string-p (value)
  "Whether VALUE is a lowercase 64-digit hexadecimal digest."
  (and (stringp value)
       (= (length value) +digest-hex-length+)
       ;; An explicit alphabet rather than DIGIT-CHAR-P: that predicate accepts
       ;; every Unicode decimal digit (Arabic-Indic, fullwidth, …), which the
       ;; original's `[a-f0-9]' class does not.
       (every (lambda (character) (and (find character "0123456789abcdef") t))
              value)))

(defun %ensure-reference (id message)
  "The digest ID names, or an ATTACHMENT-ERROR carrying MESSAGE."
  (unless (and (stringp id)
               (= (length id) (+ 7 +digest-hex-length+))
               (string= "sha256:" id :end1 7 :end2 7)
               (%digest-string-p (subseq id 7)))
    (error 'attachment-error :code :invalid-attachment-ref :message message))
  (subseq id 7))

(defun ensure-image-reference (ref)
  "REF's digest, or an ATTACHMENT-ERROR when REF is not a normalized reference."
  (%ensure-reference (image-attachment-ref-attachment-id ref)
                     "Attachment reference is invalid."))

(defun %dirname (path)
  "PATH's parent directory, as a string.

PATH is an absolute normalized path, which every caller holds, so this is string
work rather than pathname resolution."
  (eikonal.harness.util.workspace-path:dirname path))

(defun normalized-image-path (root ref)
  "The absolute immutable-object path of one normalized attachment.

The digest names a directory two digits deep so a single directory never holds
every object.  Answers without reading the object."
  (let ((sha256 (ensure-image-reference ref)))
    (join-path root "objects" (subseq sha256 0 2) sha256)))

(defun stored-file-object-path (root sha256)
  "The canonical object path every display name for SHA256 shares."
  (join-path root "file-objects" (subseq sha256 0 2) sha256))

(defun stored-file-path (root ref)
  "The absolute alias path of one stored file, ending in its sanitized name.

The digest names a directory so the display name can stay the leaf, which gives a
model or a user a path ending in the real file name."
  (let ((sha256 (ensure-file-reference ref)))
    (join-path root "files" (subseq sha256 0 2) sha256 (file-attachment-ref-name ref))))

(defparameter +javascript-trim-characters+
  (let ((characters (list #\Space #\Tab #\Newline #\Return #\Page #\Vt
                          (code-char #x00A0) (code-char #xFEFF)
                          (code-char #x2028) (code-char #x2029)
                          (code-char #x1680) (code-char #x202F)
                          (code-char #x205F) (code-char #x3000))))
    (loop for code from #x2000 to #x200A do (push (code-char code) characters))
    characters)
  "The characters `String.prototype.trim' removes at either end.

The whole WhiteSpace and LineTerminator set, which is wider than the ASCII
whitespace a Common Lisp STRING-TRIM is usually handed: a client name wrapped in a
no-break space is stripped upstream and would otherwise be stored here with it,
changing the leaf name a reference carries.")

(defun trim-javascript-whitespace (value)
  "VALUE without the whitespace `String.prototype.trim' removes at either end."
  (string-trim +javascript-trim-characters+ value))

(defun display-name (value)
  "VALUE sanitized as an image reference's display name, or NIL when it is empty.

Both separator styles are stripped by hand: a POSIX host treats `\\' as an
ordinary character, so a path operation would keep a Windows client's full local
path and leak it into the reference and the session log."
  (when value
    (let* ((slash (max (or (position #\/ value :from-end t) -1)
                       (or (position #\\ value :from-end t) -1)))
           (leaf (subseq value (1+ slash)))
           (clean (trim-javascript-whitespace (%strip-control-characters leaf))))
      (when (plusp (length clean))
        (subseq clean 0 (min 255 (length clean)))))))

(defun %strip-control-characters (value)
  "VALUE without C0 controls and DEL."
  (remove-if (lambda (character)
               (let ((code (char-code character)))
                 (or (< code 32) (= code 127))))
             value))

;;; ---------------------------------------------------------------------------
;;; Durable directories
;;; ---------------------------------------------------------------------------

(defvar *durable-homes* (make-hash-table :test #'equal)
  "Homes this process has proven durable against the filesystem root.

Mere existence is insufficient: a concurrent process may have created a directory
without syncing its parent, so every process performs that proof independently.")

(defun %sync-directory (path)
  "Flush the directory entry change named by PATH to stable storage."
  (let ((descriptor (sb-posix:open path sb-posix:o-rdonly)))
    (unwind-protect (sb-posix:fsync descriptor)
      (sb-posix:close descriptor))))

(defun %ensure-durable-directory (path boundary)
  "Create PATH privately and persist every ancestor entry up to BOUNDARY.

The walk deliberately ignores what the create reports as newly made: a concurrent
first save can create a level this process then merely observes, so \"already
existed\" is not \"already durable\".  Re-syncing a durable entry is harmless;
skipping an unsynced one is not."
  (ensure-directories (uiop:ensure-directory-pathname path) #o700)
  (sb-posix:chmod path #o700)
  (loop for level = path then parent
        for parent = (%dirname level)
        do (%sync-directory parent)
        while (not (string= parent boundary))
        while (not (string= parent level)))
  (values))

(defun %ensure-durable-home (path)
  "Prove PATH and every ancestor below the filesystem root durable, once.

Answers PATH."
  (unless (gethash path *durable-homes*)
    (%ensure-durable-directory path "/")
    (setf (gethash path *durable-homes*) t))
  path)

;;; ---------------------------------------------------------------------------
;;; Staging and publishing
;;; ---------------------------------------------------------------------------

(defun %remove-temporary (path)
  "Remove PATH, ignoring only an absent staging name."
  (handler-case (sb-posix:unlink path)
    (sb-posix:syscall-error (condition)
      (unless (= (sb-posix:syscall-errno condition) sb-posix:enoent)
        (error condition)))))

(defun %chunks (data)
  "DATA as a sequence of octet vectors.

An octet vector is one chunk; a general vector or list whose elements are octet
vectors is the ordered chunk sequence a caller streams."
  (cond ((and (vectorp data)
               ;; ARRAY-ELEMENT-TYPE answers a type specifier, which is a fresh
               ;; cons for a compound type: EQ against a literal would never hold,
               ;; so the test is a subtype check.
               (subtypep (array-element-type data) '(unsigned-byte 8)))
         (vector data))
        ((vectorp data) data)
        (t (coerce data 'vector))))

(defun %stage-immutable-object (root data signal)
  "Write DATA's chunks into one staged file and answer its facts.

Answers a plist `(:path … :boundary … :sha256 … :bytes …)'.  The staging file
carries the object's digest and exact byte count, fsynced before close, and the
staging directory is durable against ROOT's grandparent."
  (let* ((staging (join-path root "tmp"))
         (boundary (%ensure-durable-home (%dirname (%dirname root))))
         (temporary (join-path staging (random-uuid))))
    (%ensure-durable-directory staging boundary)
    (let ((descriptor nil)
          (stream nil))
      (handler-case
          (progn
            (setf descriptor (sb-posix:open
                              temporary
                              (logior sb-posix:o-creat sb-posix:o-excl sb-posix:o-wronly)
                              #o600))
            (setf stream (sb-sys:make-fd-stream descriptor :output t
                                                           :element-type '(unsigned-byte 8)
                                                           :name temporary))
            (let ((hash (make-sha256-state))
                  (bytes 0))
              (loop for chunk across (%chunks data)
                    do (throw-if-aborted signal)
                       (write-sequence chunk stream)
                       (sha256-update hash chunk)
                       (incf bytes (length chunk)))
              (throw-if-aborted signal)
              (force-output stream)
              (sb-posix:fsync descriptor)
              (throw-if-aborted signal)
              (close stream)
              (setf stream nil
                    descriptor nil)
              (list :path temporary
                    :boundary boundary
                    :sha256 (sha256-finish-hex hash)
                    :bytes bytes)))
        (error (condition)
          ;; One close per path: CLOSE releases the descriptor, so closing the raw
          ;; number afterwards could take out an unrelated fd another thread opened
          ;; in between.
          (if stream
              (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil))
              (when descriptor (handler-case (progn (sb-posix:close descriptor)) (error (condition) (declare (ignore condition)) nil))))
          (%remove-temporary temporary)
          (if (or (typep condition 'attachment-error)
                  (and signal (abort-signal-aborted-p signal)))
              (error condition)
              (error 'attachment-error
                     :code :attachment-write-failed
                     :message "Unable to persist attachment.")))))))

(defun %read-file-bytes (path)
  "The complete contents of PATH as one octet vector."
  (with-open-file (stream path :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length stream) :element-type '(unsigned-byte 8))))
      (subseq buffer 0 (read-sequence buffer stream)))))

(defun %digest-file (path)
  "The lowercase SHA-256 digest of the file at PATH."
  (with-open-file (stream path :element-type '(unsigned-byte 8))
    (let ((hash (make-sha256-state))
          (buffer (make-array (ash 1 16) :element-type '(unsigned-byte 8))))
      (loop for count = (read-sequence buffer stream)
            while (plusp count)
            do (sha256-update hash (subseq buffer 0 count)))
      (sha256-finish-hex hash))))

(defun %publish-staged-object (root target staged)
  "Link STAGED into TARGET, discard the staging name, and make both durable."
  (let ((parent (%dirname target))
        (staged-path (getf staged :path))
        (sha256 (getf staged :sha256)))
    (handler-case
        (progn
          (%ensure-durable-directory parent (getf staged :boundary))
          (handler-case (sb-posix:link staged-path target)
            (sb-posix:syscall-error (condition)
              ;; Private same-filesystem directories make EEXIST the only
              ;; recoverable link race.
              (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                (error condition))
              (unless (string= (%digest-file target) sha256)
                (error 'attachment-error
                       :code :attachment-corrupt
                       :message "Stored attachment failed integrity verification."))))
          ;; The target remains the sole link for a new object; this also
          ;; restores read-only mode when the deduplication path observed an
          ;; existing object.
          (%remove-temporary staged-path)
          (sb-posix:chmod target #o400)
          ;; Persist the target entry and close every concurrent parent-creation
          ;; window before the reference can reach a session checkpoint.
          ;; The root itself is not synced: the original tests the stop before the
          ;; sync, and its boundary is the caller's durable ancestor.
          (loop for level = parent then (%dirname level)
                while (not (string= level root))
                while (not (string= (%dirname level) level))
                do (%sync-directory level)))
      (error (condition)
        (%remove-temporary staged-path)
        (if (typep condition 'attachment-error)
            (error condition)
            (error 'attachment-error
                   :code :attachment-write-failed
                   :message "Unable to persist attachment."))))
    (values)))

(defun publish-immutable-object (root target data sha256)
  "Publish one immutable object below ROOT at TARGET from DATA.

DATA is one octet vector whose digest must be SHA256."
  (let ((staged (%stage-immutable-object root data nil)))
    (unless (string= (getf staged :sha256) sha256)
      (%remove-temporary (getf staged :path))
      (error 'attachment-error
             :code :attachment-corrupt
             :message "Attachment bytes do not match their publication digest."))
    (%publish-staged-object root target staged)))

(defun publish-immutable-object-stream (root data target-for &optional signal)
  "Stream DATA's chunks into one immutable object below ROOT.

TARGET-FOR is a function of the completed digest and byte count answering the
absolute target path.  Answers a plist `(:sha256 … :bytes …)'."
  (let ((staged (%stage-immutable-object root data signal)))
    (let ((target (handler-case (funcall target-for (getf staged :sha256) (getf staged :bytes))
                    (error (condition)
                      (%remove-temporary (getf staged :path))
                      (error condition)))))
      (%publish-staged-object root target staged)
      (list :sha256 (getf staged :sha256) :bytes (getf staged :bytes)))))

(defun publish-immutable-alias (root source target sha256)
  "Publish a second durable hard-link name TARGET for the object at SOURCE."
  (let ((parent (%dirname target)))
    (handler-case
        (progn
          (let ((boundary (%ensure-durable-home (%dirname (%dirname root)))))
            (%ensure-durable-directory parent boundary))
          (handler-case (sb-posix:link source target)
            (sb-posix:syscall-error (condition)
              (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                (error condition))
              (unless (string= (%digest-file target) sha256)
                (error 'attachment-error
                       :code :attachment-corrupt
                       :message "Stored attachment failed integrity verification."))))
          (sb-posix:chmod target #o400)
          ;; The root itself is not synced: the original tests the stop before the
          ;; sync, and its boundary is the caller's durable ancestor.
          (loop for level = parent then (%dirname level)
                while (not (string= level root))
                while (not (string= (%dirname level) level))
                do (%sync-directory level)))
      (error (condition)
        (if (typep condition 'attachment-error)
            (error condition)
            (error 'attachment-error
                   :code :attachment-write-failed
                   :message "Unable to persist attachment."))))
    (values)))

;;; ---------------------------------------------------------------------------
;;; The image half
;;; ---------------------------------------------------------------------------

(defun %image-normalization-refusal (detected)
  "A model-readable reason this source cannot be normalized without an encoder.

The refusal names the actual obstacle (16-bit PNG, GIF, metadata, ...) instead
of the generic missing-encoder sentence, because the model can act on the
former: convert to 8-bit, save a still image, strip metadata."
  (let ((type (detected-image-media-type detected))
        (depth (detected-image-depth detected)))
    (cond
      ((and (string= type "image/png") (eq depth :ushort))
       "the 16-bit PNG cannot be converted to the normalized 8-bit sRGB form in this build; convert it to an 8-bit PNG/JPEG/WebP and retry")
      ((and (string= type "image/png") (eq depth :unsupported))
       "this PNG uses a bit depth other than 8 (1/2/4/16); convert it to an 8-bit sRGB PNG/JPEG/WebP and retry")
      ((string= type "image/gif")
       "GIF (including animated GIF) cannot be normalized by this build; convert it to a still PNG/JPEG/WebP and retry")
      ((detected-image-animated detected)
       "an animated image cannot be normalized by this build; use a single-frame PNG/JPEG/WebP")
      ((detected-image-carries-metadata detected)
       "the image carries metadata/an ICC profile that this build cannot strip; re-save it without metadata and retry")
      (t
       (format nil "the image (~a, depth ~a) needs a re-encode that this build cannot perform"
               type depth)))))

(defun prepare-image-file (input limits policy)
  "Decode, normalize, and verify one submitted image without touching storage.

Answers a plist `(:data … :ref …)'.  The byte limit is judged first, on the
submitted bytes, so an oversized source is refused on its own terms.

Admission reads the header (see DETECT-IMAGE): the format is recognized by
signature, geometry and the deployment ceilings are checked, and the source is
then passed through byte-for-byte when it is already clean.  A source that needs
a re-encode (a GIF, a 16-bit raster, a file carrying metadata, or one over the
normalized pixel budget) is decoded and re-encoded through the bounded external
encoder; without an encoder installed the old readable refusal remains."
  (let* ((data (save-image-attachment-data input))
         (declared (save-image-attachment-media-type input))
         (name (save-image-attachment-name input)))
    (when (> (length data) (image-attachment-limits-max-image-bytes limits))
      (error 'attachment-error
             :code :image-too-large
             :message "Image exceeds the configured byte limit."))
    ;; The original's `inspectMetadata' refuses an empty payload before it reaches
    ;; the decoder, so the refusal is caller-correctable and needs no native
    ;; library.  The wire path turns an empty upload into `:invalid-image-base64'
    ;; first, but these members are public and called directly too.
    (when (zerop (length data))
      (error 'attachment-error :code :invalid-image :message "Image is empty."))
    (let* ((detected (detect-image
                      data
                      (list :max-pixels
                            (image-attachment-limits-max-image-pixels limits)
                            :max-dimension
                            (image-attachment-limits-max-image-dimension limits))))
           (detected-type (detected-image-media-type detected)))
      ;; A declared type comes from the caller (the extension); the sniffed type
      ;; is what the bytes are.  Admission is not allowed to store one as the
      ;; other.
      (when (and declared (stringp declared)
                 (not (string= declared detected-type)))
        (error 'attachment-error
               :code :image-type-mismatch
               :message (format nil "Declared image type ~a does not match ~a."
                                declared detected-type)))
      (let ((normalized (handler-case
                            (normalize-image data detected policy)
                          (native-image-unsupported-error ()
                            (error 'attachment-error
                                   :code :attachment-write-failed
                                   :message (%image-normalization-refusal detected)))))
            (width (detected-image-width detected))
            (height (detected-image-height detected)))
        (let* ((normalized-data (getf normalized :data))
               (sha256 (sha256-hex normalized-data))
               (ref (append
                     (list :attachment-id (format nil "sha256:~a" sha256)
                           :media-type (getf normalized :media-type)
                           :bytes (length normalized-data)
                           :width (getf normalized :width)
                           :height (getf normalized :height))
                     (when name (list :name name))
                     ;; Pass-through keeps the source dimensions; a normalized
                     ;; image records the orientation-applied source size the
                     ;; model maps coordinates back onto.
                     (unless (and (eql (getf normalized :width) width)
                                  (eql (getf normalized :height) height))
                       (list :original-dimensions
                             (list :width width :height height))))))
          (list :data normalized-data :ref ref))))))

(defun validate-image-file (input limits policy)
  "Run the full admission policy for one image without touching storage."
  (prepare-image-file input limits policy)
  (values))

(defun commit-prepared-image-file (root prepared)
  "Publish one already prepared normalized image below ROOT.

PREPARED is a plist `(:data … :ref …)'.  The bytes are verified against the
reference's digest and length before publication, so a reference can never name
bytes other than the ones it describes."
  (let* ((data (getf prepared :data))
         (ref (getf prepared :ref))
         (sha256 (ensure-image-reference ref)))
    ;; EQL, not `=': the reference's byte count is durable data, and a missing or
    ;; non-numeric one is a mismatch the original reports as corruption rather
    ;; than a type error escaping this vocabulary.
    (unless (and (string= (sha256-hex data) sha256)
                 (eql (length data) (image-attachment-ref-bytes ref)))
      (error 'attachment-error
             :code :attachment-corrupt
             :message "Prepared attachment bytes do not match their reference."))
    (publish-immutable-object root (normalized-image-path root ref) data sha256)
    ref))

(defun read-image-file (root ref &optional signal)
  "Read and verify one content-addressed image.

Answers a `StoredImageAttachment' plist `(:ref … :data …)'.  The bytes are read
and digest-verified; the reference's media type and dimensions are then checked
against a header probe (PROBE-IMAGE), which needs no raster decoder."
  (throw-if-aborted signal)
  (let ((sha256 (ensure-image-reference ref))
        (path (normalized-image-path root ref)))
    (unless (uiop:probe-file* path)
      (error 'attachment-error
             :code :attachment-not-found
             :message "Attachment object is missing."))
    (let ((data (handler-case (%read-file-bytes path)
                  (error ()
                    (throw-if-aborted signal)
                    (error 'attachment-error
                           :code :attachment-read-failed
                           :message "Unable to read image attachment.")))))
      (throw-if-aborted signal)
      (unless (string= (sha256-hex data) sha256)
        (error 'attachment-error
               :code :attachment-corrupt
               :message "Stored attachment failed integrity verification."))
      ;; The digest proves these are the exact bytes admission fully decoded, so
      ;; upstream re-derives the header fields here rather than decoding again.
      ;; The reference must agree with that header: a media type, byte count, or
      ;; geometry that does not is corruption behind a correct-looking id.
      (let ((facts (probe-image data)))
        (unless (and (equal (detected-image-media-type facts)
                            (image-attachment-ref-media-type ref))
                     (eql (detected-image-width facts) (image-attachment-ref-width ref))
                     (eql (detected-image-height facts) (image-attachment-ref-height ref)))
          (error 'attachment-error
                 :code :attachment-corrupt
                 :message "Stored attachment metadata does not match its reference.")))
      (list :ref ref :data data))))
