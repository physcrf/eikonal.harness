;;;; service.lisp --- the plugin shape as a native service
;;;;
;;;; The service takes the host's listener capability (native.compat's
;;;; LISTENER-CAPABILITY) rather than a cordis context, so this system names no
;;;; cordis symbol and the lifetime is the service's own: ACTIVATE registers,
;;;; DEACTIVATE calls every disposer the capability answered.

(in-package #:eikonal.harness.native.fs-observation)

(define-service fs-observation
    (:documentation
     "The observed-state gate, registering the four `fs/*` decisions.

ON is the listener capability `(name handler) -> disposer`.  The four listeners
occupy the single decision slot of their waterfalls: each accepts the continuation
and deliberately does not call it, which is what makes the first registered
listener the decision.")
  ((on :initarg :on :reader fs-observation-on)
   (gate :initform (make-observed-state-gate) :reader fs-observation-gate)
   (disposers :initform '() :accessor fs-observation-disposers)))

(defmethod activate ((service fs-observation))
  (let ((gate (fs-observation-gate service))
        (on (fs-observation-on service)))
    (flet ((register (name handler)
             (push (funcall on name handler) (fs-observation-disposers service))))
      (register 'fs/write-intent
                (lambda (target actor next)
                  (declare (ignore next))
                  (gate-write-intent gate target actor)))
      (register 'fs/edit-intent
                (lambda (target actor next)
                  (declare (ignore next))
                  (gate-edit-intent gate target actor)))
      (register 'fs/delete-intent
                (lambda (target actor next)
                  (declare (ignore next))
                  (gate-delete-intent gate target actor)))
      (register 'fs/observed
                (lambda (target observation actor)
                  (gate-observe gate target observation actor))))
    service))

(defmethod deactivate ((service fs-observation))
  (dolist (dispose (fs-observation-disposers service))
    (funcall dispose))
  (setf (fs-observation-disposers service) '())
  (gate-clear (fs-observation-gate service))
  (values))

(defmethod print-object ((service fs-observation) stream)
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d listeners" (length (fs-observation-disposers service)))))
