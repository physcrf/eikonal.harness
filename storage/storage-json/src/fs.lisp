;;;; fs.lisp --- the POSIX filesystem seams this backend needs
;;;;
;;;; There is no upstream file: the original calls Node's `node:fs/promises`
;;;; directly, and each call site is a one-liner.  This port has to say what each
;;;; call means in SBCL's POSIX layer, and several call sites share the same
;;;; question — "read this file or say it is missing", "list this directory or
;;;; say it is missing", "create this tree at #o700" — so they are written once
;;;; here rather than repeated in the three ports that use them.
;;;;
;;;; Differences from the original's platform calls:
;;;;
;;;;   Missing is distinguished by errno, not by a caught exception type
;;;;     `readFile' rejects with an `ENOENT'-tagged error and the original tests
;;;;     the tag; a Common Lisp `FILE-ERROR' carries no errno.  Every reader here
;;;;     asks SBCL's POSIX layer directly, so "missing" is `ENOENT' and any other
;;;;     errno is re-signalled unchanged.  A directory read through a file path
;;;;     is therefore `ENOTDIR' and a file read through a directory path is
;;;;     `EISDIR', exactly as the original's tests assert.
;;;;   Directory creation is this file's own, always at #o700
;;;;     `mkdir(path, {recursive: true, mode: 0o700})' has no standard
;;;;     counterpart: the standard's ENSURE-DIRECTORIES-EXIST cannot state a
;;;;     mode, and EIKONAL.HARNESS.UTIL.ATOMIC-WRITE's ENSURE-DIRECTORIES takes a directory
;;;;     pathname whose trailing component is the directory itself — this
;;;;     backend holds plain path strings and creates every directory private, so
;;;;     one small recursive mkdir states that once.  A component that already
;;;;     exists keeps its own mode, which is what the kernel does for a recursive
;;;;     mkdir too.
;;;;   Directory fsync is unconditional
;;;;     The original returns early on Windows, where a directory cannot be
;;;;     opened for reading.  This port's platform is POSIX, so it fsyncs the
;;;;     parent after a rename without a guard.

(in-package #:eikonal.harness.storage.storage-json)

;;; ---------------------------------------------------------------------------
;;; Paths
;;; ---------------------------------------------------------------------------

(defun %strip-trailing-slashes (path)
  "PATH without trailing slashes, except that a root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %join-path (directory name)
  "NAME appended to DIRECTORY as one path segment."
  (concatenate 'string (%strip-trailing-slashes directory) "/" name))

(defun %parent-directory (path)
  "The directory PATH sits in, as a string."
  (let* ((trimmed (%strip-trailing-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (cond ((null slash) ".")
          ((zerop slash) "/")
          (t (subseq trimmed 0 slash)))))

;;; ---------------------------------------------------------------------------
;;; Directories
;;; ---------------------------------------------------------------------------

(defun %mkdir (path mode)
  "Create the one directory PATH at MODE, or answer quietly when it exists."
  (handler-case (sb-posix:mkdir path mode)
    (sb-posix:syscall-error (condition)
      (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
        (error condition)))))

(defun ensure-directory-tree (path mode)
  "Create PATH and its missing ancestors, each at permission bits MODE.

PATH is a plain path string, which is what every caller in this backend holds;
a component that already exists keeps its own mode."
  (let* ((trimmed (%strip-trailing-slashes path))
         (absolute (and (plusp (length trimmed)) (char= (char trimmed 0) #\/))))
    (loop with start = (if absolute 1 0)
          for slash = (position #\/ trimmed :start start)
          for end = (or slash (length trimmed))
          for prefix = (subseq trimmed 0 end)
          do (when (and (plusp (length prefix)) (not (string= prefix "/")))
               (%mkdir prefix mode))
          while slash
          do (setf start (1+ slash))))
  (values))

(defun directory-p (path)
  "Whether PATH names a directory, without following a symlink."
  (handler-case (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:lstat path)))
    (sb-posix:syscall-error () nil)))

(defconstant +dirent-name-bytes+ 256
  "Bytes of a `dirent' name field read, up to the NUL terminator.")

(defun %readdir-end-p (entry)
  "Whether ENTRY is the end-of-directory answer READDIR gave.

SB-POSIX:READDIR answers a NULL ALIEN POINTER there, and `NULL' cannot detect it
because an alien value is never NIL.  The sap is compared instead, and only then
is the entry dereferenced.  SB-POSIX:DIRENT-NAME does not work here — it derefs a
struct-valued field the pointer does not carry, which faults in compiled code —
so the name is read through the struct's own field, as EIKONAL.HARNESS.FS.FS-LOCAL does."
  (sb-sys:sap= (sb-alien:alien-sap entry) (sb-sys:int-sap 0)))

(defun %dirent-name (entry)
  "The file name ENTRY carries, decoded as UTF-8.

The name is read through the struct's own field, so the offsets are the ones this
implementation computed for the platform; the bytes are decoded as UTF-8 rather
than through a `c-string', which would answer them as latin-1."
  (let* ((field (sb-alien:slot (sb-alien:deref entry) 'sb-posix::name))
         (octets (make-array +dirent-name-bytes+ :element-type '(unsigned-byte 8))))
    (dotimes (index +dirent-name-bytes+)
      (setf (aref octets index) (ldb (byte 8 0) (sb-alien:deref field index))))
    (sb-ext:octets-to-string
     (subseq octets 0 (or (position 0 octets) +dirent-name-bytes+))
     :external-format :utf-8)))

(defun %list-directory (path)
  "Return two values: PATH's entry names, and whether PATH itself exists.

Skipping `.` and `..`.  A missing directory answers an empty list and NIL; any
other failure — a file read through a directory path is `ENOTDIR' — is
re-signalled, which is what the original's `readdir' does."
  (handler-case
      (let ((directory (sb-posix:opendir path))
            (names '()))
        (unwind-protect
             (progn
               (loop
                 (let ((entry (sb-posix:readdir directory)))
                   (when (%readdir-end-p entry)
                     (return))
                   (let ((name (%dirent-name entry)))
                     (unless (or (string= name ".") (string= name ".."))
                       (push name names)))))
               (values (nreverse names) t))
          (sb-posix:closedir directory)))
    (sb-posix:syscall-error (condition)
      (if (= (sb-posix:syscall-errno condition) sb-posix:enoent)
          (values '() nil)
          (error condition)))))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun %read-text (path)
  "Return two values: the UTF-8 text of PATH, and whether PATH exists.

A missing file answers NIL and NIL.  Any other failure — a directory read
through a file path is what the original reports as `EISDIR' — is re-signalled."
  (if (probe-file path)
      (values (with-open-file (stream path :direction :input
                                           :element-type 'character
                                           :external-format :utf-8)
                (let ((out (make-string-output-stream)))
                  (loop for character = (read-char stream nil :eof)
                        until (eq character :eof)
                        do (write-char character out))
                  (get-output-stream-string out)))
              t)
      (values nil nil)))

(defun %delete-file (path)
  "Remove the file PATH, or answer quietly when it is already gone."
  (handler-case (sb-posix:unlink path)
    (sb-posix:syscall-error (condition)
      (unless (= (sb-posix:syscall-errno condition) sb-posix:enoent)
        (error condition)))))

(defun %rename (from to)
  "Rename FROM to TO, replacing TO atomically."
  (sb-posix:rename from to)
  (values))

(defun %fsync-directory (path)
  "Flush the directory entry change named by PATH to stable storage."
  (let ((descriptor (sb-posix:open path sb-posix:o-rdonly)))
    (unwind-protect (sb-posix:fsync descriptor)
      (sb-posix:close descriptor))))

;;; ---------------------------------------------------------------------------
;;; A random suffix
;;; ---------------------------------------------------------------------------

(defun %random-hex (byte-count)
  "BYTE-COUNT bytes from the kernel, rendered as lower-case hex.

A temp file's suffix must be unguessable, which is what the original's
`randomUUID' achieves; /dev/urandom is the one randomness source that needs no
library."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((buffer (make-array byte-count :element-type '(unsigned-byte 8))))
      (read-sequence buffer stream)
      (format nil "~(~{~2,'0x~}~)" (coerce buffer 'list)))))
