;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.util.timeout/tests)

(def-suite timeout-suite
  :description "Deadline fusion, idle watching, and timeout classification.")

(in-suite timeout-suite)

(defun seconds ()
  "Seconds since an arbitrary epoch, for the polling helper below."
  (/ (get-internal-real-time) internal-time-units-per-second))

(defun wait-until-aborted (signal &optional (limit 2.0))
  "Poll SIGNAL until it aborts, or LIMIT seconds pass, and return whether it did.

The timer's callback interrupts this thread rather than running on one of its own,
so polling sees the latch as soon as the timer fires; the limit is what keeps a
timer that never fires from hanging the suite."
  (let ((deadline (+ (seconds) limit)))
    (loop
      (when (abort-signal-aborted-p signal) (return t))
      (when (> (seconds) deadline) (return nil))
      (sleep 0.005))))

(defun aborted-with (reason)
  "A signal that has already aborted with REASON."
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal reason)
    signal))

(defun a-nan ()
  "A quiet NaN, for the checks that exist to refuse one.

SBCL exports no NaN constant, and every arithmetic route to one traps: (/ 0.0 0.0)
signals FLOATING-POINT-INVALID-OPERATION and so does (- inf inf).  Building the bit
pattern is the only way to hand a NaN to a check, and the checks below are the
reason the value has to be reachable at all."
  (sb-kernel:make-double-float #x7ff80000 0))

(defun an-infinity ()
  "Positive infinity, which SBCL does export a constant for."
  sb-ext:double-float-positive-infinity)

(defun error-message-of (thunk)
  "The message THUNK's error carries, or NIL when THUNK returned normally."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests timeout-suite "Harness timeout Common Lisp port")
