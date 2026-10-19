;;;; suite.lisp --- the suite, its helpers, and the entry point

(in-package #:eikonal.harness.storage.storage/tests)

(def-suite storage-suite
  :description "The storage hub: the named-backend registry, the mounted data forms, and the unit vocabulary.")

(in-suite storage-suite)

;;; ---------------------------------------------------------------------------
;;; A backend with nothing but a close, and the assertions about refusals
;;; ---------------------------------------------------------------------------

(defclass stub-backend (storage-backend)
  ((closes :initform 0 :accessor stub-backend-closes))
  (:documentation
   "A backend that serves no facet and counts its closes.

The count is how a case shows that disposal left the medium alone, which is the
one part of the registration contract the original pins in prose rather than in
a case."))

(defmethod backend-close ((backend stub-backend))
  (incf (stub-backend-closes backend)))

(defun signalled-with-code (code thunk)
  "Call THUNK and answer whether it signalled a STORAGE-ERROR carrying CODE.

A different condition, or none at all, answers NIL, so a case that expects a code
fails instead of passing on the wrong refusal."
  (handler-case (progn (funcall thunk) nil)
    (storage-error (condition) (eq code (storage-error-code condition)))
    (error () nil)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'storage-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness storage Common Lisp port~%" passed)
    (unless passed
      (error "The harness storage test suite failed."))
    passed))