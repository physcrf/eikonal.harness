;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.jobs.jobs/tests)

(def-suite jobs-suite
  :description "The background-job registry seam: a concrete subclass serves the abstract API, one implementation per context, and the bare seam refuses to mount.")

(in-suite jobs-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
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
  (let* ((results (run 'jobs-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness background-job registry seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness background-job registry seam test suite failed."))
    passed))