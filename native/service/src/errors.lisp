;;;; errors.lisp --- the conditions a composition can fail with
;;;;
;;;; Each condition names the thing that is wrong (a service, a dependency, a
;;;; cycle) and reads as one sentence in the debugger.  No condition carries a
;;;; numeric or keyword code: the migration's rule is that a code exists only
;;;; for outward projection (docs/error-projection.md), and nothing here leaves
;;;; the process.

(in-package #:eikonal.harness.native.service)

(define-condition service-error (error)
  ((message :initarg :message :reader service-error-message))
  (:report (lambda (condition stream)
             (write-string (service-error-message condition) stream))))

(define-condition missing-dependency (service-error)
  ((service :initarg :service :reader missing-dependency-service)
   (dependency :initarg :dependency :reader missing-dependency-dependency))
  (:default-initargs
   :message "a service names a dependency that is not registered"))

(define-condition duplicate-service (service-error)
  ((name :initarg :name :reader duplicate-service-name))
  (:default-initargs
   :message "a service name is registered twice"))

(define-condition dependency-cycle (service-error)
  ((services :initarg :services :reader dependency-cycle-services))
  (:default-initargs
   :message "the dependency graph has a cycle"))

(define-condition context-already-started (service-error)
  ()
  (:default-initargs
   :message "the context is already started"))

(define-condition service-not-active (service-error)
  ((service :initarg :service :reader service-not-active-service))
  (:default-initargs
   :message "the service is not active"))

(define-condition service-activation-failed (service-error)
  ((service :initarg :service :reader service-activation-failed-service)
   (cause :initarg :cause :initform nil :reader service-activation-failed-cause))
  (:default-initargs :message "a service failed to activate"))

(define-condition unknown-service (service-error)
  ((name :initarg :name :reader unknown-service-name))
  (:default-initargs
   :message "no service is registered under that name"))

(defmethod initialize-instance :after ((condition missing-dependency) &key service dependency)
  "Fill the report from the two names, which are the whole answer."
  (setf (slot-value condition 'message)
        (format nil "service ~s depends on ~s, which is not registered"
                service dependency)))

(defmethod initialize-instance :after ((condition duplicate-service) &key name)
  (setf (slot-value condition 'message)
        (format nil "service ~s is already registered" name)))

(defmethod initialize-instance :after ((condition dependency-cycle) &key services)
  (setf (slot-value condition 'message)
        (format nil "dependency cycle through ~{~s~^ -> ~}" services)))

(defmethod initialize-instance :after ((condition service-not-active) &key service)
  (setf (slot-value condition 'message)
        (format nil "service ~s is not active" service)))

(defmethod initialize-instance :after ((condition service-activation-failed)
                                       &key service cause)
  (setf (slot-value condition 'message)
        (if cause
            (format nil "service ~s failed to activate: ~a" service cause)
            (format nil "service ~s failed to activate" service))))

(defmethod initialize-instance :after ((condition unknown-service) &key name)
  (setf (slot-value condition 'message)
        (format nil "no service is registered as ~s" name)))
