;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.identity.anonymous-user-id/tests)

(def-suite anonymous-user-id-suite
  :description "One random identity per harness home, minted once and kept.")

(in-suite anonymous-user-id-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun make-scratch-dir ()
  "Create a fresh directory under the temporary directory and answer its path.

Every test gets its own, because the id is memoized per resolved file path: two
tests sharing a home would share an id and the second would never touch the disk."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-anon-id-~6,'0x" base (incf *counter*))
        when (handler-case (progn (ensure-directories-exist
                                   (uiop:ensure-directory-pathname path))
                                  t)
               (error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, a plain file included.

The entry is inspected with LSTAT rather than turned into a directory pathname
first: ENSURE-DIRECTORY-PATHNAME makes every name look like a directory, so a
file inside a scratch tree would be skipped and left behind."
  (let ((stats (handler-case (sb-posix:lstat path)
                 (sb-posix:syscall-error () nil))))
    (when stats
      (let ((mode (sb-posix:stat-mode stats)))
        (cond ((sb-posix:s-isdir mode)
               (let ((base (uiop:ensure-directory-pathname path)))
                 (dolist (entry (append (uiop:directory-files base)
                                        (uiop:subdirectories base)))
                   (remove-tree (strip-slashes (namestring entry))))
                 (sb-posix:rmdir (strip-slashes (namestring base)))))
              (t (sb-posix:unlink path))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Files and the environment
;;; ---------------------------------------------------------------------------

(defun id-file (home)
  "The id file inside HOME."
  (format nil "~a/~a" (strip-slashes home) +anonymous-user-id-file-name+))

(defun read-text (path)
  "PATH's content, read as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

(defun write-text (path content)
  "Write CONTENT to PATH with the process's default permissions."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defmacro with-dsh-home ((value) &body body)
  "Run BODY with $DSH_HOME set to VALUE, restoring the previous value after.

VALUE NIL means the variable is unset, which is the state a fresh process starts
in and the one the default-resolution case is about."
  `(let ((previous (uiop:getenv "DSH_HOME"))
         (had-previous (not (null (uiop:getenv "DSH_HOME")))))
     (unwind-protect
          (progn
            (if ,value
                (sb-posix:setenv "DSH_HOME" ,value 1)
                (sb-posix:unsetenv "DSH_HOME"))
            ,@body)
       (if had-previous
           (sb-posix:setenv "DSH_HOME" previous 1)
           (sb-posix:unsetenv "DSH_HOME")))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status.  Every scratch
directory the run created is removed again."
  (let ((*scratch-dirs* '())
        (*counter* 0))
    (unwind-protect
         (let* ((results (run 'anonymous-user-id-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness anonymous user id Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness anonymous user id test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (ignore-errors (remove-tree directory))))))
