;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.subprocess.subprocess/tests)

(def-suite subprocess-suite
  :description "The subprocess capability seam: its vocabulary, its service and its abstract members, its inherited control channel, and its credential scrub.")

(in-suite subprocess-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose
;;; type specifier SBCL evaluates, so a case that writes a bare condition name
;;; there compiles a variable reference and fails as an unbound variable.  These
;;; two helpers take the condition as a value and are the ones the rest of the
;;; checkout already uses.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The refusal is what this port matches by, which is what lets a case read the
wording a surface would render without pinning it to a condition class."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'subprocess-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness subprocess seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness subprocess seam test suite failed."))
    passed))
