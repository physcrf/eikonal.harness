;;;; store.lisp --- storage mechanics for the local spill backend
;;;;
;;;; Port of @deepseek-ai/dsh-spill-local (src/store.ts).
;;;;
;;;; Nothing in this file knows about cordis.  It is private session-scoped
;;;; directory selection, safe-name derivation, path-traversal protection, and the
;;;; exclusive owner-only write, so the backend's policy and its storage mechanics
;;;; can be read apart.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Paths are strings, joined by hand
;;;;     The original leans on node's path module.  UIOP has nothing that joins
;;;;     one segment the way `path.join` does, and MERGE-PATHNAMES would read a
;;;;     segment holding a wildcard or a dot as syntax rather than as a name, so
;;;;     the four operations this package needs are spelled out: %JOIN, %PARENT,
;;;;     %BASENAME, and %TRIM-SLASHES.
;;;;
;;;;   The directory digest is MD5, not SHA-256
;;;;     A session directory is named after twelve hexadecimal digits of a digest
;;;;     of the session id.  Nothing verifies that digest: it is a namespace label
;;;;     that has to be stable and to scatter ids across directories, and twelve
;;;;     hex digits are 48 bits whichever digest produced them.  SBCL ships MD5,
;;;;     so that is what this uses.
;;;;
;;;;   Randomness comes from the system random source
;;;;     `randomBytes(6)` and the suffix `mkdtemp` draws are both
;;;;     DSH.UTIL.CRYPTO:RANDOM-OCTETS over /dev/urandom.  The alphabet is
;;;;     mkdtemp's own, and the two names this package mints are the two the
;;;;     original mints: six characters for a private root, twelve hex digits for
;;;;     a spill file.
;;;;
;;;;   Times are Unix epoch seconds
;;;;     `mtimeMs` is milliseconds here; SB-POSIX:STAT-MTIME and SB-POSIX:UTIMES
;;;;     count seconds from the Unix epoch, so the whole package counts seconds.
;;;;     See CLEANUP.LISP for the cutoff the sweep compares against.
;;;;
;;;; The escape in ENCODE-SEGMENT walks UTF-16 code units, because the original's
;;;; `charCodeAt` does and the escape has to stay injective over the strings the
;;;; original could have encoded: a character above U+FFFF is two units there and
;;;; is split into its surrogate pair here, so both spell the same `~XXXX` pairs.

(in-package #:dsh.spill.spill-local)

(defparameter +default-root-prefix+ "dsh-spill-"
  "The prefix shared by private-root creation and startup discovery.")

;;; ---------------------------------------------------------------------------
;;; Paths
;;; ---------------------------------------------------------------------------

(defun %trim-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash.

UIOP:TRUENAME* answers a directory with a trailing slash and MKDIR-TEMP's result
is joined to one, so this is where a path becomes the form the rest of the file
compares and joins."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/))
          do (decf end))
    (subseq path 0 end)))

(defun %join (directory name)
  "DIRECTORY and NAME as one path, the way `path.join` joins one segment."
  (if (string= directory "/")
      (concatenate 'string "/" name)
      (concatenate 'string (%trim-slashes directory) "/" name)))

(defun %parent (path)
  "PATH without its last segment, the way `path.dirname` does it.

Only absolute paths reach this: the sweep walks up from a canonical root, and the
root's own parent is the root."
  (let* ((trimmed (%trim-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (if (and slash (plusp slash))
        (%trim-slashes (subseq trimmed 0 slash))
        "/")))

(defun %basename (path)
  "PATH's last segment."
  (let* ((trimmed (%trim-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (if slash (subseq trimmed (1+ slash)) trimmed)))

(defun %normalize-absolute (path)
  "PATH with empty, `.`, and `..` segments folded away.

The original gets this from `path.resolve`.  UIOP:ENSURE-ABSOLUTE-PATHNAME is not
the same operation: it answers NIL for a relative path and folds nothing away."
  (let ((segments '()))
    (dolist (segment (uiop:split-string path :separator "/"))
      (cond ((or (string= segment "") (string= segment ".")) nil)
            ((string= segment "..") (pop segments))
            (t (push segment segments))))
    (if segments
        (format nil "/~{~a~^/~}" (nreverse segments))
        "/")))

(defun %absolute-path (path)
  "PATH made absolute and normalized against the working directory."
  (%normalize-absolute
   (namestring (merge-pathnames (uiop:parse-native-namestring path)
                                (uiop:getcwd)))))

(defparameter +unix-epoch-offset+ 2208988800
  "The seconds between 1900, where GET-UNIVERSAL-TIME counts from, and the Unix epoch.")

(defun unix-now ()
  "The current time as Unix epoch seconds, the unit SB-POSIX counts in.

This is the port's own addition: SB-POSIX:STAT-MTIME, SB-POSIX:UTIMES, and the
sweep's cutoff all count seconds from the Unix epoch, and a caller that wants to
compare against a cutoff or age a file needs one of those seconds."
  (- (get-universal-time) +unix-epoch-offset+))

;;; ---------------------------------------------------------------------------
;;; Errors
;;; ---------------------------------------------------------------------------

(defun is-errno (condition code)
  "Whether CONDITION is a system call failure with errno CODE.

The original takes a string code such as `'ENOENT'`; this takes the number, which
is what SB-POSIX:SYSCALL-ERRNO answers, so a caller writes SB-POSIX:ENOENT.  A
CONDITION that is not a system call failure never matches, which is the original's
`error instanceof Error && error.code === code`."
  (and (typep condition 'sb-posix:syscall-error)
       (eql (sb-posix:syscall-errno condition) code)))

;;; ---------------------------------------------------------------------------
;;; Names
;;; ---------------------------------------------------------------------------

(defun %code-units (string)
  "STRING's UTF-16 code units, the units the original's `charCodeAt` walks.

A character above U+FFFF is two units in the original, so it is split into its
surrogate pair here; the escape is four hexadecimal digits either way, which is
what keeps ENCODE-SEGMENT injective over the strings the original could encode."
  (let ((units '()))
    (loop for character across string
          for code = (char-code character)
          do (if (< code #x10000)
                 (push code units)
                 (let ((offset (- code #x10000)))
                   (push (+ #xD800 (ash offset -10)) units)
                   (push (+ #xDC00 (logand offset #x3ff)) units))))
    (nreverse units)))

(defun %safe-code-unit-p (unit)
  "Whether UNIT is one the original keeps literal.

That is `[A-Za-z0-9._-]` minus `~`, which is escaped like everything else."
  (and (/= unit #x7e)
       (or (<= #x30 unit #x39)          ; 0-9
           (<= #x61 unit #x7a)          ; a-z
           (<= #x41 unit #x5a)          ; A-Z
           (member unit '(#x2e #x5f #x2d)))))  ; . _ -

(defun encode-segment (raw)
  "Encode RAW as one safe path segment, injectively over every input.

A session id or a suggested name is untrusted, so this neutralizes `../`,
absolute paths, NUL, and separators before any filesystem use.  Each code unit is
kept literal when it is in `[A-Za-z0-9._-]` and escaped as `~XXXX` otherwise, and
`~` is itself escaped, so the mapping is reversible and distinct inputs never
collide.  The whole-segment tokens `.` and `..` are escaped so they can never
traverse, and the empty string encodes to `~` rather than to an empty segment."
  (cond ((zerop (length raw)) "~")
        ((string= raw ".") "~002E")
        ((string= raw "..") "~002E~002E")
        (t (with-output-to-string (stream)
             (dolist (unit (%code-units raw))
               (if (%safe-code-unit-p unit)
                   (write-char (code-char unit) stream)
                   (format stream "~~~4,'0X" unit)))))))

(defun %hexadecimal (octets)
  "OCTETS as lowercase hexadecimal, two digits per octet."
  (format nil "~(~{~2,'0x~}~)" (coerce octets 'list)))

(defun %hash12 (text)
  "Twelve hexadecimal digits derived from TEXT; see the file header for the digest."
  (subseq (%hexadecimal
           (sb-md5:md5sum-sequence (sb-ext:string-to-octets text
                                                            :external-format :utf-8)))
          0 12))

(defun session-dir (root session-id)
  "The stable session-scoped directory under ROOT that SESSION-ID owns."
  (%join root (concatenate 'string "session-" (%hash12 session-id))))

;;; ---------------------------------------------------------------------------
;;; The private root
;;; ---------------------------------------------------------------------------

(defparameter +root-suffix-alphabet+
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
  "The characters MKDIR-TEMP draws its six-character suffix from.")

(defun %root-suffix ()
  "Six characters from the alphabet MKDIR-TEMP uses."
  (let ((octets (dsh.util.crypto:random-octets 6)))
    (map 'string (lambda (octet) (char +root-suffix-alphabet+ (mod octet 62)))
         octets)))

(defparameter *private-root* nil
  "The private per-process root once one has been made, else NIL.

The original memoizes the same value in a module-level binding.")

(defun private-root ()
  "The lazily created private per-process spill root.

The first call makes an owner-only directory under the temporary directory, the
counterpart of `mkdtempSync(join(tmpdir(), 'dsh-spill-'))`, and later calls answer
the same path."
  (or *private-root*
      (setf *private-root* (%make-private-root))))

(defun %mkdir-private-root (path)
  "Create PATH owner-only, or NIL when the name is taken."
  (handler-case (progn (sb-posix:mkdir path #o700) t)
    (sb-posix:syscall-error (condition)
      (unless (is-errno condition sb-posix:eexist)
        (error condition))
      nil)))

(defun %make-private-root ()
  "Make a fresh private root, retrying a name another process already took."
  (loop for path = (%join (%trim-slashes (namestring (uiop:temporary-directory)))
                          (concatenate 'string +default-root-prefix+
                                       (%root-suffix)))
        when (%mkdir-private-root path)
          return path))

;;; ---------------------------------------------------------------------------
;;; The write
;;; ---------------------------------------------------------------------------

(defun %mkdir-recursive (directory)
  "Create DIRECTORY and every missing parent of it, each owner-only.

The original asks node for `mkdir(dir, {recursive: true, mode: 0o700})`, and node
applies the mode to every directory it creates.  UIOP:ENSURE-ALL-DIRECTORIES-EXIST
would create them with the process defaults instead, so the walk is spelled out
and an existing directory is not an error."
  (let ((prefix ""))
    (dolist (part (uiop:split-string directory :separator "/"))
      (unless (string= part "")
        (setf prefix (concatenate 'string prefix "/" part))
        (handler-case (sb-posix:mkdir prefix #o700)
          (sb-posix:syscall-error (condition)
            (unless (is-errno condition sb-posix:eexist)
              (error condition))))))))

(defun %write-exclusive (path content)
  "Write CONTENT to a new PATH that no one else may read or overwrite.

The file is opened with O-EXCL so an existing name is an error rather than a
silent overwrite, and the text is encoded as UTF-8 through the stream.  Returns
(VALUES PATH BYTES), the byte count being what the original gets from
`Buffer.byteLength(content, 'utf8')`."
  (let ((stream (sb-sys:make-fd-stream
                 (sb-posix:open path (logior sb-posix:o-wronly
                                             sb-posix:o-creat
                                             sb-posix:o-excl)
                                #o600)
                 :output t :element-type 'character :external-format :utf-8)))
    (unwind-protect (write-string content stream)
      (close stream)))
  (values path (length (sb-ext:string-to-octets content :external-format :utf-8))))

(defun save-text-file (root session-id suggested-name content)
  "Write CONTENT to a fresh owner-only file below its private session directory.

Returns (VALUES PATH BYTES).  The name is unpredictable, so two saves of the same
suggested name never collide, and the whole suggested name is one encoded segment,
so it can neither traverse nor leave the session directory.  A session directory
removed between the mkdir and the open is remade and the write retried, which is
what keeps a startup sweep that prunes empty directories from racing a live
writer into a failure."
  (let ((directory (session-dir root session-id))
        (path nil))
    (loop
      (setf path (%join directory
                        (concatenate 'string (%hexadecimal
                                              (dsh.util.crypto:random-octets 6))
                                     "-" (encode-segment suggested-name))))
      (%mkdir-recursive directory)
      (handler-case (return (%write-exclusive path content))
        (sb-posix:syscall-error (condition)
          (unless (is-errno condition sb-posix:enoent)
            (error condition)))))))
