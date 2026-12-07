;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The backend is a native service: every fixture constructs it with an
;;;; explicit :NAME and mounts it through NATIVE-CONTEXT-PLUGIN, whose :PROVIDE
;;;; mapping puts the instance under EIKONAL.HARNESS.NATIVE.FS:+FS-SERVICE-NAME+
;;;; — the key a consumer resolves.  A fixture reads it back with
;;;; HOST-SERVICE, the same route production code takes, so a case never reaches
;;;; through a Cordis plugin spec or a context config slot.

(in-package #:eikonal.harness.native.fs-local/tests)

(def-suite fs-local-suite
  :description "The local filesystem backend: resolution, reads, atomic writes, and edits.")

(in-suite fs-local-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun make-scratch-dir (&optional (prefix "dsh-fs-test-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a~6,'0x" base prefix
                           (logand (+ (incf *counter*) (random #x1000000)) #xffffff))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (push path *scratch-dirs*)
             (return path)))

(defun entries (path)
  "The bare names of PATH's entries, including a dangling symbolic link.

This is the mechanics layer's own listing, so it is the one the backend uses and
the one a fixture must be cleaned up with: SBCL's DIRECTORY would either replace a
symbolic link by its target or drop a dangling one."
  (directory-entry-names path))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (ignore-errors (sb-posix:stat-mode (sb-posix:lstat path)))))
    (cond
      ((null mode) nil)
      ((sb-posix:s-isdir mode)
       (dolist (name (entries path))
         (remove-tree (join path name)))
       (sb-posix:rmdir path))
      (t (sb-posix:unlink path))))
  (values))

(defun join (directory name)
  "DIRECTORY and NAME as one path."
  (format nil "~a/~a" (string-right-trim "/" directory) name))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun exists-p (path)
  "Whether PATH exists, counted the way an LSTAT counts it.

A dangling symlink counts, which is why this is not a probe."
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun read-file-bytes (path)
  "PATH's content as octets."
  (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length stream) :element-type '(unsigned-byte 8))))
      (subseq buffer 0 (read-sequence buffer stream)))))

(defun read-file (path)
  "PATH's content, decoded as UTF-8."
  (sb-ext:octets-to-string (read-file-bytes path) :external-format :utf-8))

(defun write-file (path content)
  "Write CONTENT to PATH as UTF-8, replacing whatever is there."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create :external-format :utf-8)
    (write-string content stream))
  path)

(defun write-file-bytes (path octets)
  "Write OCTETS to PATH, replacing whatever is there."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :element-type '(unsigned-byte 8))
    (write-sequence octets stream))
  path)

(defun make-directory (path)
  "Create PATH and every missing parent of it."
  (ensure-directories-exist (uiop:ensure-directory-pathname path))
  path)

(defun octets (string)
  "STRING as a UTF-8 octet vector."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun bytes (&rest values)
  "VALUES as an octet vector."
  (make-array (length values) :element-type '(unsigned-byte 8)
                              :initial-contents values))

(defun joined-text (chunks)
  "The text a chunk vector carries."
  (apply #'concatenate 'string (coerce chunks 'list)))

(defun join-lines (lines)
  "LINES joined by newlines, with no trailing newline."
  (with-output-to-string (out)
    (loop for (line . rest) on lines
          do (write-string line out)
             (when rest (write-char #\Newline out)))))

(defun realpath (path)
  "PATH's canonical form."
  (sb-unix:unix-realpath (string-right-trim "/" path)))

(defun local-target (path)
  "PATH as a local target plist, the way the original's helper spells it."
  (list :display-path path :target-key path))

(defun path-segments (path)
  "PATH's non-empty segments."
  (remove "" (uiop:split-string (string-right-trim "/" path) :separator "/")
          :test #'string=))

(defun relative-path (from to)
  "TO spelled relative to the directory FROM.

The counterpart of `path.relative`, for the one spec that needs a relative cwd."
  (let* ((from-segments (path-segments from))
         (to-segments (path-segments to))
         (common (loop for a in from-segments
                       for b in to-segments
                       while (string= a b)
                       count 1)))
    (format nil "~{~a~^/~}"
            (append (make-list (- (length from-segments) common)
                               :initial-element "..")
                    (nthcdr common to-segments)))))

;;; ---------------------------------------------------------------------------
;;; Abort signals
;;; ---------------------------------------------------------------------------

(defun abort-signal ()
  "An already-aborted cancellation signal."
  (eikonal.harness.util.timeout:abort-signal-abort (eikonal.harness.util.timeout:make-abort-signal)))

(defun live-signal ()
  "A cancellation signal that has not fired."
  (eikonal.harness.util.timeout:make-abort-signal))

;;; ---------------------------------------------------------------------------
;;; Failure observation
;;; ---------------------------------------------------------------------------

(defun signalled (thunk)
  "Call THUNK, answering the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun errno-of (thunk)
  "The errno THUNK's kernel failure reports, or NIL."
  (let ((condition (signalled thunk)))
    (and (typep condition 'sb-posix:syscall-error)
         (sb-posix:syscall-errno condition))))

(defmacro is-fs-code (code &body body)
  "Assert that BODY signals an FS-ERROR carrying CODE, and answer the condition."
  `(let ((condition (signalled (lambda () ,@body))))
     (is (typep condition 'fs-error))
     (is (string= ,code (eikonal.harness.native.llm:harness.error.code condition)))
     condition))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status.
Every scratch directory the run created is removed first."
  (let ((*scratch-dirs* '())
        (*counter* 0))
    (unwind-protect
         (let* ((results (run 'fs-local-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness local filesystem backend Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness local filesystem backend test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (ignore-errors (remove-tree directory))))))
