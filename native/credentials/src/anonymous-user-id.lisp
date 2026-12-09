;;;; index.lisp --- one anonymous identity per harness home
;;;;
;;;; Port of `packages/identity/anonymous-user-id/src/index.ts`.
;;;;
;;;; The id is a random UUID persisted as a bare line in `.anonymous-user-id`
;;;; inside the harness home RESOLVE-DSH-HOME picks, and it is never derived from
;;;; the hostname, a network address, a git remote, or any other identifying
;;;; source.  It is scoped to the home rather than to the machine, so every
;;;; process sharing one `$DSH_HOME` reports the same id and deleting the file
;;;; mints a fresh identity on the next launch.
;;;;
;;;; Reads and writes are synchronous, which they already are upstream, and the
;;;; result is memoized per resolved file path: one process touches the disk once
;;;; and a file deleted mid-run keeps the process's id until the next launch.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The brand is dropped
;;;;     `AnonymousUserId` is a `Branded<'AnonymousUserId'>` string whose only
;;;;     constructor is an identity cast, so there is nothing to port: a Common
;;;;     Lisp string is a string.  The file-name constant is kept, being the name
;;;;     a caller imports and the name the original's tests assert against.
;;;;
;;;;   The environment seam is the resolved home
;;;;     `AnonymousUserIdOptions.env` exists so a caller can inject `DSH_HOME`,
;;;;     which is how the original's tests point at a temporary home.  A
;;;;     plist-valued option would have to be threaded through RESOLVE-DSH-HOME,
;;;;     which reads the process environment directly, so the port takes the
;;;;     resolved home itself and hands it to that function's CONFIGURED
;;;;     argument.  The precedence is the same: a stated home outranks `$DSH_HOME`
;;;;     exactly as a stated environment record does.
;;;;
;;;;   The UUID pattern is a character walk
;;;;     The original tests a regular expression with the `i` flag.  The shape is
;;;;     fixed at 36 characters and four hyphen positions, and DIGIT-CHAR-P
;;;;     already accepts both cases, so the check is written out rather than
;;;;     pulling in a regular-expression engine for one pattern.
;;;;
;;;;   The exclusive create is the standard's
;;;;     `writeFileSync(..., { flag: 'wx' })` is O_CREAT with O_EXCL.  OPEN with
;;;;     `:IF-EXISTS NIL` and `:IF-DOES-NOT-EXIST :CREATE` answers NIL instead of
;;;;     opening an existing file, which is the same exclusivity without a
;;;;     platform-specific binding.  The mode is the umask's default either way,
;;;;     as the original states none.

(in-package #:eikonal.harness.native.anonymous-user-id)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +anonymous-user-id-file-name+ ".anonymous-user-id"
  :test #'equalp
  :documentation "File inside the harness home storing the id: a bare UUID line, no wrapper.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string, and SBCL
compares a redefined constant by EQL while two equal strings never are.")

;;; ---------------------------------------------------------------------------
;;; Persistence
;;; ---------------------------------------------------------------------------

(defun %uuid-shape-p (value)
  "Return T when VALUE is a hyphenated hexadecimal identifier.

Eight, four, four, four, and twelve hexadecimal digits separated by hyphens,
either case, which is the shape the original's pattern accepts.  This is looser
than EIKONAL.HARNESS.UTIL.CRYPTO's UUID type, which also pins the version and variant
nibbles: an id written by another tool is adopted when it has this shape, and
that is the point of validating on read."
  (and (stringp value)
       (= (length value) 36)
       (loop for index from 0 below 36
             for character = (char value index)
             always (if (member index '(8 13 18 23))
                        (char= character #\-)
                        (and (digit-char-p character 16) t)))))

(defun %read-persisted-id (file)
  "The valid id persisted at FILE, or NIL when it is absent or corrupt.

An unreadable file is an absent one: the caller mints and persists a fresh id,
which is also the answer when the text is not an identifier.  Surrounding
whitespace is tolerated, as `text.trim()` tolerates it."
  (let ((text (handler-case (progn (uiop:read-file-string file)) (error (condition) (declare (ignore condition)) nil))))
    (when text
      (let ((value (string-trim '(#\Space #\Tab #\Newline #\Return #\Page) text)))
        (when (%uuid-shape-p value) value)))))

(defun %write-exclusive (file content)
  "Write CONTENT to FILE, answering NIL when FILE already existed.

The create is exclusive, so two processes starting at once cannot both believe
they minted the identity.  Any other failure — a read-only home, a parent that is
a file — is signalled, which is what tells the caller to take the best-effort
path."
  (let ((stream (open file
                      :direction :output
                      :if-exists nil
                      :if-does-not-exist :create
                      :element-type 'character
                      :external-format :utf-8)))
    (when stream
      (unwind-protect
           (write-string content stream)
        (close stream))
      t)))

(defun %write-verbatim (file content)
  "Write CONTENT to FILE, replacing whatever was there.

The overwrite path, reached once a corrupt file has been found and the exclusive
create has been refused: a file that holds no identifier is repaired rather than
adopted."
  (with-open-file (stream file
                          :direction :output
                          :if-exists :supersede
                          :if-does-not-exist :create
                          :element-type 'character
                          :external-format :utf-8)
    (write-string content stream)))

(defun %mint (file created)
  "Persist CREATED at FILE and answer the id this run should use.

An exclusive-create refusal covers both a concurrent winner and a pre-existing
corrupt file: the reread adopts a valid winner, and an invalid reread falls
through to the overwrite path.  A create that fails outright — a read-only home —
takes the same path, and a write failure there is contained, because an
unwritable home must not block the feedback and telemetry this id exists for."
  (let ((content (format nil "~a~%" created)))
    (flet ((adopt ()
             (or (%read-persisted-id file)
                 (progn
                   (handler-case (progn (%write-verbatim file content)) (error (condition) (declare (ignore condition)) nil))
                   created))))
      (handler-case
          (progn
            (ensure-directories-exist (uiop:pathname-directory-pathname file))
            (if (%write-exclusive file content) created (adopt)))
        (error () (adopt))))))

;;; ---------------------------------------------------------------------------
;;; The id
;;; ---------------------------------------------------------------------------

(defparameter *memo* (make-hash-table :test #'equal)
  "Process-lifetime ids keyed by resolved file path.

Keyed by path rather than by home so that distinct test homes never share an id,
which is the original's reason for keying its Map the same way.  A DEFPARAMETER
rather than a DEFCONSTANT, because a hash table cannot be re-established by an
EQL comparison on reload.")

(defun get-or-create-anonymous-user-id (&optional options)
  "Return the harness home's anonymous user id, minting one on first use.

OPTIONS is a plist with two optional members.  `:DSH-HOME` is the harness home to
use, defaulting to `$DSH_HOME` and then `~/.dsh`.  `:RANDOM-UUID` is the
generator, defaulting to EIKONAL.HARNESS.UTIL.CRYPTO:RANDOM-UUID, and exists so a test can
place a value between the initial read and the exclusive create.

The id is memoized per resolved file path for the lifetime of the process, so a
file deleted mid-run keeps the id this process already answered.  Persistence is
best-effort: a home that cannot be written still yields a usable id, so a report
is never blocked by a read-only filesystem."
  (let* ((file (join-path (resolve-dsh-home (getf options :dsh-home))
                          +anonymous-user-id-file-name+))
         (cached (gethash file *memo*)))
    (when cached
      (return-from get-or-create-anonymous-user-id cached))
    (let ((id (%read-persisted-id file)))
      (unless id
        (let ((created (funcall (or (getf options :random-uuid) #'random-uuid))))
          (setf id (%mint file created))))
      (setf (gethash file *memo*) id)
      id)))
