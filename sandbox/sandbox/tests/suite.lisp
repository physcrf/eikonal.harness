;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.sandbox.sandbox/tests)

(def-suite sandbox-suite
  :description "The process-sandbox seam: its fail-closed error, its escalation choreography, its writable roots, and its runner diagnostics.")

(in-suite sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch paths
;;; ---------------------------------------------------------------------------
;;; The cases that need a real path need one that is unique per process and gone
;;; afterwards.  A root is made through MAKE-SCRATCH-DIR, which remembers it, and
;;; RUN-TESTS removes everything remembered once the run is over — the original's
;;; `afterAll' teardown.  A path that is NOT a directory (a runner that is never
;;; spawned, a symlink) is made through MAKE-SCRATCH-PATH and removed by its case.

(defparameter *scratch-counter* 0
  "How many scratch paths this process has made, for unique names.")

(defparameter *scratch-roots* '()
  "Every scratch root this process has made and not yet removed.")

(defun make-scratch-path (prefix)
  "A fresh unique path under the platform temporary area, named with PREFIX."
  (merge-pathnames (format nil "~a-~d-~d" prefix (sb-posix:getpid)
                           (incf *scratch-counter*))
                   (uiop:temporary-directory)))

(defun make-scratch-dir ()
  "A fresh empty directory under the platform temporary area, remembered for teardown."
  (let ((directory (uiop:ensure-directory-pathname
                    (make-scratch-path "dsh-sandbox"))))
    (ensure-directories-exist directory)
    (push directory *scratch-roots*)
    directory))

(defun make-scratch-dir-name ()
  "A fresh empty directory under the platform temporary area, as a string with no
trailing separator — the spelling a caller names as a workspace root."
  (string-right-trim "/" (namestring (make-scratch-dir))))

(defun remove-scratch-roots ()
  "Remove every scratch root this process made, ignoring one that is already gone."
  (dolist (root (shiftf *scratch-roots* '()))
    (ignore-errors
      (uiop:delete-directory-tree root :validate t :if-does-not-exist :ignore))))

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The failures that are not a typed error carry no class to match, so the report is
what this port can match — the same reason the original matches by message."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'sandbox-suite))
         (passed (results-status results)))
    (remove-scratch-roots)
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness process-sandbox seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness process-sandbox seam test suite failed."))
    passed))
