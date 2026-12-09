;;;; file-store.lisp --- verbatim content-addressed file storage
;;;;
;;;; Port of `file-store.ts`.
;;;;
;;;; Files carry no admission limits and are stored byte for byte: the object is
;;;; addressed by the SHA-256 of its exact bytes, and every display name for one
;;;; digest is a hard link beside the canonical object.  None of this needs the
;;;; native image library, so the whole file is ported.
;;;;
;;;; Differences from the original:
;;;;
;;;;   SHA-256 is this port's own, and a read verifies incrementally
;;;;     See SHA256.LISP.  The read folds each bounded chunk into the digest as it
;;;;     is answered, so the end of the file is the one place integration can
;;;;     fail, which is where upstream's generator throws too.
;;;;   The chunk reader is a function, not an async generator
;;;;     A synchronous port has no async iteration, so READ-FILE-STREAM-VERBATIM
;;;;     answers a function of no arguments that returns the next chunk or NIL;
;;;;     FILE-STREAM-CHUNKS is that reader.  The file is still never collected:
;;;;     one 64 KiB buffer is refilled per call and only the bytes read are
;;;;     answered.  The final call verifies the byte count and the digest after
;;;;     every chunk has been answered, exactly as the generator does.
;;;;   A sanitized name is bounded by UTF-8 bytes
;;;;     `utf8Prefix(value, 255)' keeps the longest prefix whose UTF-8 length fits;
;;;;     JS `slice(0, 255)' would count code units, which is a different name for a
;;;;     multibyte one.
;;;;   An absent object is decided by the filesystem
;;;;     The original tests `error.code === 'ENOENT''; here the path is probed, so
;;;;     a permission refusal surfaces as a read failure rather than as absence.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; Display names
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +reserved-device-names+ '("con" "prn" "aux" "nul"
    "com1" "com2" "com3" "com4" "com5" "com6" "com7" "com8" "com9"
    "lpt1" "lpt2" "lpt3" "lpt4" "lpt5" "lpt6" "lpt7" "lpt8" "lpt9")
  :test #'equalp
  :documentation "Stems Windows refuses as file names, so a reference stays valid everywhere.")

(defun %strip-trailing-dots-and-spaces (value)
  "VALUE without its trailing dots and spaces."
  (let ((end (length value)))
    (loop while (and (plusp end)
                     (let ((character (char value (1- end))))
                       (or (char= character #\.) (char= character #\Space))))
          do (decf end))
    (subseq value 0 end)))

(defun %replace-windows-invalid (value)
  "VALUE with the characters Windows refuses in a file name replaced by `_'."
  (map 'string (lambda (character)
                 (if (find character "<>:\"|?*") #\_ character))
       value))

(defun %utf8-prefix (value max-bytes)
  "The longest prefix of VALUE whose UTF-8 encoding fits MAX-BYTES."
  (let ((octets 0)
        (end 0))
    (loop for index from 0 below (length value)
          for size = (length (sb-ext:string-to-octets (string (char value index))
                                                      :external-format :utf-8))
          while (<= (+ octets size) max-bytes)
          do (incf octets size)
             (setf end (1+ index)))
    (subseq value 0 end)))

(defun %reserved-device-name-p (value)
  "Whether VALUE's stem is a reserved Windows device name."
  (let* ((dot (position #\. value))
         (stem (%strip-trailing-dots-and-spaces (if dot (subseq value 0 dot) value))))
    (not (null (member (string-downcase stem) +reserved-device-names+ :test #'string=)))))

(defun file-leaf-name (value)
  "VALUE sanitized into a leaf name safe to store on every supported filesystem.

Both separator styles are stripped by hand: a POSIX host treats `\\' as an
ordinary character, so a path operation would keep a Windows client's full local
path and leak it into the reference and the session log.  An absent, empty, or
dot-only name becomes `file'."
  (if (null value)
      "file"
      (let* ((separator (max (or (position #\/ value :from-end t) -1)
                             (or (position #\\ value :from-end t) -1)))
             (leaf (subseq value (1+ separator)))
             (clean (%strip-trailing-dots-and-spaces
                     (trim-javascript-whitespace
                      (%replace-windows-invalid
                       (%strip-control-characters leaf))))))
        (when (%reserved-device-name-p clean)
          (setf clean (concatenate 'string "_" clean)))
        (setf clean (%strip-trailing-dots-and-spaces (%utf8-prefix clean 255)))
        (if (or (string= clean "") (string= clean ".") (string= clean ".."))
            "file"
            clean))))

;;; ---------------------------------------------------------------------------
;;; References
;;; ---------------------------------------------------------------------------

(defun ensure-file-reference (ref)
  "REF's digest, or an ATTACHMENT-ERROR when REF is not a stored file reference.

The display name must be the sanitized leaf of itself, so a reference whose name
still carries a client path is refused rather than resolved."
  (let ((id (file-attachment-ref-attachment-id ref))
        (name (file-attachment-ref-name ref)))
    (unless (and (stringp id)
                 (= (length id) (+ 7 +digest-hex-length+))
                 (string= "sha256:" id :end1 7 :end2 7)
                 (%digest-string-p (subseq id 7))
                 (stringp name)
                 (string= name (file-leaf-name name)))
      (error 'attachment-error
             :code :invalid-attachment-ref
             :message "File attachment reference is invalid."))
    (subseq id 7)))

;;; ---------------------------------------------------------------------------
;;; Saving
;;; ---------------------------------------------------------------------------

(defun save-file-verbatim (root input)
  "Commit INPUT's exact bytes below ROOT and answer the file reference.

INPUT is a `SaveFileAttachment' plist: `:data' octets and an optional `:name'.
Answers a `FileAttachmentRef' plist."
  (let* ((data (save-file-attachment-data input))
         (sha256 (sha256-hex data))
         (ref (list :attachment-id (format nil "sha256:~a" sha256)
                    :name (file-leaf-name (save-file-attachment-name input))
                    :bytes (length data)))
         (object (stored-file-object-path root sha256)))
    (publish-immutable-object root object data sha256)
    (publish-immutable-alias root object (stored-file-path root ref) sha256)
    ref))

(defun save-file-stream-verbatim (root input)
  "Commit INPUT's ordered chunks below ROOT and answer the file reference.

INPUT is a `SaveFileStreamAttachment' plist: `:data' as a vector of octet-vector
chunks, an optional `:signal', and an optional `:name'.  The digest is taken while
the chunks are written, so the target path is derived from the completed object
rather than known in advance."
  (let* ((name (file-leaf-name (save-file-stream-attachment-name input)))
         (signal (save-file-stream-attachment-signal input))
         (stored (publish-immutable-object-stream
                  root
                  (save-file-stream-attachment-data input)
                  (lambda (sha256 bytes)
                    (declare (ignore bytes))
                    (stored-file-object-path root sha256))
                  signal))
         (sha256 (getf stored :sha256))
         (ref (list :attachment-id (format nil "sha256:~a" sha256)
                    :name name
                    :bytes (getf stored :bytes))))
    (throw-if-aborted signal)
    (publish-immutable-alias root (stored-file-object-path root sha256)
                             (stored-file-path root ref) sha256)
    (throw-if-aborted signal)
    ref))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defparameter +read-chunk-bytes+ (ash 1 16)
  "Bytes one read answers, matching the original's stream high-water mark.")

(defun file-stream-chunks (root ref &optional signal)
  "Answer a reader over REF's stored bytes.

The reader is a function of no arguments answering the next chunk of octet bytes,
or NIL once the object is exhausted.  Integrity is verified when the end is
reached: a byte-count or digest mismatch signals then, after every chunk has been
answered, which is where the original's generator throws."
  (throw-if-aborted signal)
  (let* ((sha256 (ensure-file-reference ref))
         (path (stored-file-path root ref)))
    (unless (uiop:probe-file* path)
      (error 'attachment-error
             :code :attachment-not-found
             :message "File attachment object is missing."))
    ;; The descriptor is opened by the first read, as the original's generator is:
    ;; a reader that is never called holds no descriptor.  One that is abandoned
    ;; mid-file releases it when the closure is collected, because a synchronous
    ;; port has no `finally' to run at an abandoned iteration.
    (let ((stream nil)
          (buffer (make-array +read-chunk-bytes+ :element-type '(unsigned-byte 8)))
          (hash (make-sha256-state))
          (bytes 0)
          (finished nil))
      (lambda ()
        (throw-if-aborted signal)
        (if finished
            nil
            (let ((count (handler-case
                             (progn
                               (unless stream
                                 (setf stream (open path :element-type '(unsigned-byte 8))))
                               (read-sequence buffer stream))
                           (error ()
                             (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil))
                             (setf finished t)
                             (throw-if-aborted signal)
                             (error 'attachment-error
                                    :code :attachment-read-failed
                                    :message "Unable to read file attachment.")))))
              (if (zerop count)
                  (progn
                    (close stream)
                    (setf finished t)
                    (unless (and (eql bytes (file-attachment-ref-bytes ref))
                                 (string= (sha256-finish-hex hash) sha256))
                      (error 'attachment-error
                             :code :attachment-corrupt
                             :message "Stored file attachment failed integrity verification."))
                    nil)
                  (let ((chunk (subseq buffer 0 count)))
                    (sha256-update hash chunk)
                    (incf bytes count)
                    chunk))))))))

(defun read-file-stream-verbatim (root ref &optional signal)
  "The reader over REF's stored bytes; see FILE-STREAM-CHUNKS."
  (file-stream-chunks root ref signal))
