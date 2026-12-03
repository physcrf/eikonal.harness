;;;; errors.lisp --- the conditions a composition can fail with
;;;;
;;;; Each condition names the thing that is wrong (a service, a dependency, a
;;;; cycle) and reports it from its own slots.  Reports are computed rather than
;;;; carried in a message slot: SBCL's MAKE-CONDITION does not run an
;;;; INITIALIZE-INSTANCE :after method the way MAKE-INSTANCE does, so a report
;;;; that depended on one read as the bare default whenever the condition was
;;;; signalled with ERROR.
;;;;
;;;; No condition carries a numeric or keyword code: a code exists only for
;;;; outward projection (docs/error-projection.md), and nothing here leaves the
;;;; process.

(in-package #:eikonal.harness.native.service)

(define-condition service-error (error)
  ((message :initarg :message :initform "service composition error"
            :reader service-error-message))
  (:report (lambda (condition stream)
             (write-string (service-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; The protocol refusal every capability seam shares
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-condition (condition)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:documentation
   "Base for the refusal an abstract protocol member signals.

OBJECT-CLASS is the class of the object the call reached and OPERATION the
member's name.  A capability seam mixes this into its own family root so every
seam reports the same sentence and exports the same two readers.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

(define-condition missing-dependency (service-error)
  ((service :initarg :service :reader missing-dependency-service)
   (dependency :initarg :dependency :reader missing-dependency-dependency))
  (:report (lambda (condition stream)
             (format stream "service ~s depends on ~s, which is not registered"
                     (missing-dependency-service condition)
                     (missing-dependency-dependency condition)))))

(define-condition duplicate-service (service-error)
  ((name :initarg :name :reader duplicate-service-name))
  (:report (lambda (condition stream)
             (format stream "service ~s is already registered"
                     (duplicate-service-name condition)))))

(define-condition dependency-cycle (service-error)
  ((services :initarg :services :reader dependency-cycle-services))
  (:report (lambda (condition stream)
             (format stream "dependency cycle through ~{~s~^ -> ~}"
                     (dependency-cycle-services condition)))))

(define-condition context-already-started (service-error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "the context is already started" stream))))

(define-condition service-not-active (service-error)
  ((service :initarg :service :reader service-not-active-service))
  (:report (lambda (condition stream)
             (format stream "service ~s is not active"
                     (service-not-active-service condition)))))

(define-condition service-activation-failed (service-error)
  ((service :initarg :service :reader service-activation-failed-service)
   (cause :initarg :cause :initform nil :reader service-activation-failed-cause))
  (:report (lambda (condition stream)
             (let ((cause (service-activation-failed-cause condition)))
               (format stream "service ~s failed to activate~@[: ~a~]"
                       (service-activation-failed-service condition)
                       cause)))))

(define-condition unknown-service (service-error)
  ((name :initarg :name :reader unknown-service-name))
  (:report (lambda (condition stream)
             (format stream "no service is registered as ~s"
                     (unknown-service-name condition)))))
