;;;; install-registry.lisp --- the install requests one manager owns at a time
;;;;
;;;; Port of the `installs' map and the `waitForInstall'/`cancelInstall' answers in
;;;; `packages/boot/plugin-manager/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   The registry is a hash table of control records
;;;;     A control record is `(:request-id … :phase … :abort FUNCTION :result VALUE)'; the
;;;;     original keeps a Map of objects carrying a promise, an AbortController, and a
;;;;     phase.
;;;;   Waiting is the caller's
;;;;     `wait-for-install' answers the recorded result or NIL; a caller with a real
;;;;     future waits on it before recording.  The three-phase state machine, the
;;;;     cancellation answers, and the "completed results are not retained" rule are
;;;;     what this module owns.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +install-phases+ '(:checking :installing :applying)
  "The phases one installation passes through, in order.

`:applying' is the point of no return: cancelling then would leave the profile
half-changed, so it answers `:too-late'.")

(defstruct (install-registry (:constructor make-install-registry ()))
  "The installations this manager owns, keyed by request id."
  (controls (make-hash-table :test #'equal)))

(defun register-install (registry request-id control)
  "Record CONTROL under REQUEST-ID."
  (setf (gethash request-id (install-registry-controls registry)) control)
  control)

(defun install-control-phase (control)
  (getf control :phase))

(defun set-install-phase (control phase)
  "Move CONTROL to PHASE, which must be one of the three the original defines."
  (unless (member phase +install-phases+ :test #'eq)
    (error "plugin-manager: ~s is not an installation phase" phase))
  (setf (getf control :phase) phase)
  control)

(defun install-control-for (registry request-id)
  "CONTROL recorded under REQUEST-ID, or NIL."
  (gethash request-id (install-registry-controls registry)))

(defun wait-for-install (registry request-id)
  "The result recorded for REQUEST-ID, or NIL.

NIL establishes neither success nor cancellation: a completed result is not retained,
so an unknown request and a cancelled one answer alike."
  (let ((control (install-control-for registry request-id)))
    (and control (getf control :result))))

(defun record-install-result (registry request-id result)
  "Record RESULT for REQUEST-ID and drop the request, as completion does."
  (let ((control (install-control-for registry request-id)))
    (when control
      (setf (getf control :result) result))
    (remhash request-id (install-registry-controls registry))
    result))

(defun cancel-install (registry request-id)
  "Ask for REQUEST-ID's installation to stop, answering the cancellation status.

`:not-running' for an unknown request, `:too-late' once the bundle is being applied,
`:cancelled' after the abort was requested."
  (let ((control (install-control-for registry request-id)))
    (cond
      ((null control) (list :status :not-running))
      ((eq (install-control-phase control) :applying) (list :status :too-late))
      (t
       (let ((abort (getf control :abort)))
         (when abort (funcall abort)))
       (list :status :cancelled)))))
