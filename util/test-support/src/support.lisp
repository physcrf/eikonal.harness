;;;; support.lisp --- the helpers every suite was writing for itself
;;;;
;;;; This is not a port: no upstream package corresponds to it.  It exists because the same six
;;;; lines appeared in twenty-odd test files — catching a refusal's text, catching a condition's
;;;; code, building UTF-8 octets, and the `run-tests' epilogue.  Keeping them in one place means a
;;;; suite's failure output is the same everywhere, and a new suite starts with the helpers rather
;;;; than a copy of somebody else's.
;;;;
;;;; The helpers deliberately catch `error' rather than a specific condition: a test that expects a
;;;; refusal must fail loudly when the call *succeeds*, and `refusal-of' answering NIL is how that
;;;; shows up in an `is' assertion.

(in-package #:eikonal.harness.util.test-support)

(defun condition-of (thunk)
  "The condition THUNK signalled, or NIL when it returned normally."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun refusal-of (thunk)
  "The report THUNK signalled, or NIL when it returned normally.

The report is the string a caller would see, so an assertion can search for the member it expects
without depending on the condition's class."
  (let ((condition (condition-of thunk)))
    (and condition (princ-to-string condition))))

(defun code-of (thunk accessor)
  "ACCESSOR's value on the condition THUNK signalled, or NIL.

ACCESSOR is the condition's own reader (`workflow-error-code', `session-query-sqlite-error-code'),
so the assertion names the code without repeating the class."
  (let ((condition (condition-of thunk)))
    (when (and condition (typep condition 'error))
      (funcall accessor condition))))

(defun octets (text)
  "TEXT as its UTF-8 octets."
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun octet-vector (&rest values)
  "VALUES as an octet vector."
  (make-array (length values) :element-type '(unsigned-byte 8) :initial-contents values))

(defmacro define-test-runner (name suite label &key cleanup)
  "Define NAME as the epilogue every suite runs: run SUITE, explain, print, and fail loudly.

The failure block is what a batch runner greps for, so it is written once here instead of once per
system with a different label.  CLEANUP, when given, runs once after the suite even when it
signals; a non-zero answer fails the run, so a suite that leaves scratch roots behind cannot pass
silently."
  ;; The FiveAM names are written out, not read in this package: a bare `run' here would intern
  ;; `eikonal.harness.util.test-support::run', which is not the function the expansion needs.
  `(defun ,name ()
     (let ((passed nil)
           (cleanup-failures 0))
       (unwind-protect
            (let ((results (fiveam:run ',suite)))
              (setf passed (fiveam:results-status results))
              (fiveam:explain! results))
         (when ,cleanup
           (setf cleanup-failures (funcall ,cleanup))))
       (let ((ok (and passed (zerop cleanup-failures))))
         (format t "~&~:[FAILED~;PASSED~]: ~a~%" ok ,label)
         (unless ok
           (error "~a failed." ,label))
         ok))))
