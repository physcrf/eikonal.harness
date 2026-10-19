;;;; suite.lisp --- the test suite, its fixtures, and its entry point

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(def-suite plugin-manager-suite
  :description "Common Lisp port of the profile plugin manager.")

(in-suite plugin-manager-suite)

(defvar *directory* nil
  "Scratch directory the patch-layer tests write into, bound by RUN-TESTS.")

(defun scratch-file (name)
  "A fresh path inside the scratch directory, as a string."
  (eikonal.harness.util.home-paths:join-path (string-right-trim "/" (namestring *directory*)) name))

(defun write-text (file text)
  "Write TEXT to FILE, the way an editor writes a file."
  (with-open-file (stream file :direction :output :if-exists :supersede
                               :if-does-not-exist :create)
    (write-string text stream))
  file)

(defun read-text (file)
  "The text of FILE."
  (uiop:read-file-string file))

(defun file-mode (file)
  "The permission bits of FILE."
  (logand (sb-posix:stat-mode (sb-posix:stat file)) #o777))

(defun refusal-of (spec)
  "The INVALID-INSTALL-SPEC-ERROR SPEC raises."
  (handler-case (progn (parse-install-spec spec) nil)
    (invalid-install-spec-error (condition) condition)))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((*directory* (uiop:ensure-directory-pathname
                      (format nil "/tmp/dsh-plugin-manager-~a/" (random 1000000)))))
    (ensure-directories-exist *directory*)
    (unwind-protect
         (let* ((results (run 'plugin-manager-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: eikonal.harness.boot.plugin-manager Common Lisp port~%" passed)
           (unless passed
             (error "eikonal.harness.boot.plugin-manager test suite failed"))
           t)
      (uiop:delete-directory-tree *directory* :validate t :if-does-not-exist :ignore))))
