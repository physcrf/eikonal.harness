;;;; suite.lisp --- suite definition and filesystem helpers
;;;;
;;;; The package works on real files, so the tests work on a real directory
;;;; rather than a stub.  What the tests are about is exactly the part that
;;;; stubs would replace: which inode ends up at the target, with which mode, and
;;;; what a second writer sees while the first holds the lock.

(in-package #:eikonal.harness.util.atomic-write/tests)

(def-suite atomic-write-suite
  :description "Atomic replacement and the cross-process writer lock.")

(in-suite atomic-write-suite)

(defvar *scratch-counter* 0
  "Distinguishes the scratch directories of one run.")

(defun scratch ()
  "A fresh empty directory for one test to work in.

Named after the process and a counter so that two runs, or two threads, cannot
land on the same tree."
  (let ((directory (format nil "/tmp/dsh-util-atomic-write-~a-~a/"
                           (sb-posix:getpid) (incf *scratch-counter*))))
    (sb-posix:mkdir directory #o700)
    (pathname directory)))

(defun delete-tree (directory)
  "Remove DIRECTORY and everything under it, ignoring entries already gone.

The tests build their own trees, so this walks them rather than reaching for a
library."
  (dolist (pattern '("**/*.*" "**/*" "*.*" "*"))
    (dolist (path (ignore-errors (directory (merge-pathnames pattern directory))))
      (ignore-errors (delete-file path))
      (ignore-errors (sb-posix:rmdir (namestring path)))))
  (ignore-errors (sb-posix:rmdir (namestring directory))))

(defmacro with-scratch ((variable) &body body)
  "Bind VARIABLE to a fresh directory, removed when BODY leaves."
  `(let ((,variable (scratch)))
     (unwind-protect (progn ,@body)
       (delete-tree ,variable))))

(defun read-file (pathname)
  "The whole content of PATHNAME, decoded as UTF-8."
  (with-open-file (stream pathname :external-format :utf-8)
    (let ((buffer (make-string 4096)))
      (with-output-to-string (out)
        (loop for count = (read-sequence buffer stream)
              while (plusp count)
              do (write-string buffer out :end count))))))

(defun write-file (pathname content)
  "Create PATHNAME holding CONTENT, with no claim about atomicity."
  (with-open-file (stream pathname :direction :output :if-exists :supersede
                                   :external-format :utf-8)
    (write-string content stream)))

(defun file-mode (pathname)
  "The permission bits of PATHNAME."
  (logand (sb-posix:stat-mode (sb-posix:stat (namestring pathname))) #o777))

(defun symlink-p (pathname)
  "Whether PATHNAME is itself a symbolic link, rather than what it points at."
  (= sb-posix:s-iflnk
     (logand sb-posix:s-ifmt
             (sb-posix:stat-mode (sb-posix:lstat (namestring pathname))))))

(defun parent-directory (pathname)
  "The directory PATHNAME sits in."
  (make-pathname :name nil :type nil :defaults pathname))

(defun entries (directory)
  "The name of every entry directly under DIRECTORY, sorted.

Both patterns are needed because a name wildcard alone matches only names
without a type, and a type wildcard alone only names with one."
  (sort (remove-duplicates
         (mapcar #'file-namestring
                 (append (directory (merge-pathnames "*.*" directory))
                         (directory (merge-pathnames "*" directory)))))
        #'string<))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'atomic-write-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness atomic-write Common Lisp port~%" passed)
    (unless passed
      (error "The harness atomic-write test suite failed."))
    passed))
