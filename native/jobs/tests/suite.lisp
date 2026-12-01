;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the fixtures in `jobs/jobs/tests/service.spec.ts' and
;;;; `jobs/jobs/tests/events.spec.ts'.  A case that used to construct a registry
;;;; subclass against a context and let Cordis register it mounts the native
;;;; registry through the shared jobs testkit instead: the compat adapter provides
;;;; it under +JOBS-SERVICE-NAME+, the key a consumer resolves, and the native
;;;; seam's bridge keeps the legacy spelling working in both directions.

(in-package #:eikonal.harness.native.jobs/tests)

(def-suite jobs-suite
  :description "The background-job registry seam: a concrete subclass serves the abstract API, one implementation per tree key, and the bare seam refuses to mount.")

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

(eikonal.harness.util.test-support:define-test-runner
    run-tests jobs-suite "Native harness background-job registry seam")
