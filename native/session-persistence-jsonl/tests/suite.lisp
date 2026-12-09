;;;; suite.lisp --- the suite, its helpers, and its entry point
;;;;
;;;; Phase A of the ported JSONL backend spec files: the format helpers and the
;;;; log scanner from `jsonl.spec.ts', the lease cases from `lease.spec.ts' that
;;;; exercise the lease directly, and the handle bookkeeping from `storage.ts'.
;;;;
;;;; The scratch-directory idiom and the reporting style are the ones
;;;; `storage/storage-json/tests/suite.lisp' uses: every directory a case creates
;;;; is remembered and removed by RUN-TESTS, and a leak is reported as a failure.
;;;; The comparison helper is this suite's own: a JSON object is a plist here, so
;;;; order-insensitive comparison is what makes a ported assertion assert what the
;;;; original's Vitest `toEqual' did.

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(def-suite jsonl-suite
  :description "Phase A of the JSONL session-persistence backend: format, lease, and storage runtime.")

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, object entry order disregarded."
  (deep-equal-json a b))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-with-code (code thunk)
  "Call THUNK and answer whether it signalled a JSONL-ERROR carrying CODE."
  (handler-case (progn (funcall thunk) nil)
    (jsonl-error (condition) (eq code (jsonl-error-code condition)))
    (error () nil)))

(defun octets (&rest pieces)
  "The UTF-8 octets of PIECES concatenated."
  (sb-ext:string-to-octets (apply #'concatenate 'string pieces)
                           :external-format :utf-8))

(defun json-line (value)
  "VALUE written as one JSONL record, newline included, as octets."
  (octets (json-stringify value) (string #\Newline)))

(defun json-seq (values)
  "VALUES as a newline-terminated JSONL byte buffer."
  (apply #'octets
         (append (loop for value in values
                       collect (concatenate 'string (json-stringify value) (string #\Newline)))
                 nil)))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that a root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-jsonl-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

(defun exists-p (path)
  "Whether PATH exists."
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun make-path (directory name)
  "DIRECTORY with NAME appended as one segment."
  (concatenate 'string (strip-slashes directory) "/" name))

(defun ensure-dir-tree (path mode)
  "Create PATH and its missing ancestors, each at MODE."
  (let* ((trimmed (strip-slashes path))
         (absolute (and (plusp (length trimmed)) (char= (char trimmed 0) #\/))))
    (loop with start = (if absolute 1 0)
          for slash = (position #\/ trimmed :start start)
          for end = (or slash (length trimmed))
          for prefix = (subseq trimmed 0 end)
          do (when (and (plusp (length prefix)) (not (string= prefix "/")))
               (handler-case (sb-posix:mkdir prefix mode)
                 (sb-posix:syscall-error (condition)
                   (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                     (error condition)))))
          while slash
          do (setf start (1+ slash))))
  (values))

(defun path-dirname (path)
  "PATH's directory, or `.` when it has none."
  (let ((directory (directory-namestring path)))
    (if (string= directory "") "." (strip-slashes directory))))

(defun ends-with-p (string suffix)
  "Whether STRING ends with SUFFIX."
  (and (>= (length string) (length suffix))
       (string= suffix string :start2 (- (length string) (length suffix)))))

(defun file-identity (path)
  "PATH's stat identity as a plist."
  (let ((stat (sb-posix:stat path)))
    (list :dev (sb-posix:stat-dev stat) :ino (sb-posix:stat-ino stat)
          :size (sb-posix:stat-size stat) :mtime (sb-posix:stat-mtime stat)
          :ctime (sb-posix:stat-ctime stat))))

(defun identity-text (identity)
  "IDENTITY's change token."
  (format nil "~d:~d:~d:~d:~d"
          (getf identity :dev) (getf identity :ino) (getf identity :size)
          (getf identity :mtime) (getf identity :ctime)))

(defun entry-names (path)
  "PATH's entry names (files and directories), or NIL when it is not a directory."
  (if (and (probe-file path) (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:stat path))))
      (let ((directory (uiop:ensure-directory-pathname path))
            (names '()))
        (dolist (file (uiop:directory-files directory))
          (push (file-namestring file) names))
        (dolist (sub (uiop:subdirectories directory))
          (let ((dir (pathname-directory sub)))
            (when (and dir (stringp (car (last dir))))
              (push (car (last dir)) names))))
        (remove-duplicates (nreverse names) :test #'string=))
      '()))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(test the-zstd-reason-sets-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-zstd
          (reason) eikonal.harness.native.session-persistence-jsonl::+zstd-scan-reasons+
        (:magic nil))))
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-decoder
          (reason) eikonal.harness.native.session-persistence-jsonl::+zstd-decoder-reasons+
        (:closed nil)))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status.
Every scratch directory the run created is removed first; a leak is reported and,
when the suite itself passed, signalled too."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'jsonl-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: JSONL session-persistence backend port~%"
                   passed)
           (unless passed
             (error "The JSONL session-persistence backend test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
