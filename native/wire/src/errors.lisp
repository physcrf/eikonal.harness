;;;; errors.lisp --- wire protocol failures

(in-package #:eikonal.harness.native.wire)

(define-condition wire-error (error)
  ((message :initarg :message :reader wire-error-message))
  (:report (lambda (condition stream)
             (write-string (wire-error-message condition) stream))))

(define-condition unknown-wire-exit (wire-error)
  ((name :initarg :name :reader unknown-wire-exit-name))
  (:default-initargs :message "no wire exit is registered under that name"))

(define-condition duplicate-wire-exit (wire-error)
  ((name :initarg :name :reader duplicate-wire-exit-name))
  (:default-initargs :message "a wire exit is registered twice"))

(define-condition decode-not-supported (wire-error)
  ((name :initarg :name :reader decode-not-supported-name))
  (:default-initargs :message "this wire exit is encode-only"))

(define-condition invalid-wire-exit (wire-error)
  ((reason :initarg :reason :reader invalid-wire-exit-reason))
  (:default-initargs :message "the wire exit declaration is invalid"))

(defmethod initialize-instance :after ((condition unknown-wire-exit) &key name)
  (setf (slot-value condition 'message)
        (format nil "no wire exit is registered as ~s" name)))

(defmethod initialize-instance :after ((condition duplicate-wire-exit) &key name)
  (setf (slot-value condition 'message)
        (format nil "wire exit ~s is already registered" name)))

(defmethod initialize-instance :after ((condition decode-not-supported) &key name)
  (setf (slot-value condition 'message)
        (format nil "wire exit ~s has no decoder" name)))

(defmethod initialize-instance :after ((condition invalid-wire-exit) &key reason)
  (setf (slot-value condition 'message)
        (format nil "invalid wire exit: ~a" reason)))
