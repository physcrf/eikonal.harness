;;;; errors.lisp --- configuration failures
;;;;
;;;; A malformed configuration is a composition error, so it signals at load
;;;; time with the field named.  There is no numeric code: nothing here crosses
;;;; the wire (docs/error-projection.md).

(in-package #:eikonal.harness.native.config)

(define-condition config-error (error)
  ((message :initarg :message :reader config-error-message))
  (:report (lambda (condition stream)
             (write-string (config-error-message condition) stream))))

(define-condition config-unknown-field (config-error)
  ((name :initarg :name :reader config-unknown-field-name))
  (:default-initargs :message "the configuration states a field its schema does not declare"))

(define-condition config-type-error (config-error)
  ((field :initarg :field :reader config-type-error-field)
   (value :initarg :value :reader config-type-error-value)
   (expected :initarg :expected :reader config-type-error-expected))
  (:default-initargs :message "the configuration value has the wrong type"))

(define-condition config-missing-field (config-error)
  ((name :initarg :name :reader config-missing-field-name))
  (:default-initargs :message "a required configuration field is absent"))

(defmethod initialize-instance :after ((condition config-unknown-field) &key name)
  (setf (slot-value condition 'message)
        (format nil "unknown configuration field ~s" name)))

(defmethod initialize-instance :after ((condition config-type-error) &key field value expected)
  (setf (slot-value condition 'message)
        (format nil "configuration field ~s expects ~a, got ~s"
                field expected value)))

(defmethod initialize-instance :after ((condition config-missing-field) &key name)
  (setf (slot-value condition 'message)
        (format nil "required configuration field ~s is absent" name)))
