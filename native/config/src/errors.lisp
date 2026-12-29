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

(defun %field-label (name)
  "NAME as the lowercase field label configuration reports use."
  (string-downcase (symbol-name name)))

(defmethod config-error-message ((condition config-unknown-field))
  "The report for CONDITION, naming the field it does not declare.

Conditions made through MAKE-CONDITION do not run INITIALIZE-INSTANCE methods,
so the field-aware message is computed by the reader rather than stored on the
default-initargs slot."
  (format nil "unknown configuration field ~a"
          (%field-label (config-unknown-field-name condition))))

(defmethod config-error-message ((condition config-type-error))
  "The report for CONDITION, naming the field, its expected type, and its value."
  (format nil "configuration field ~a expects ~a, got ~s"
          (%field-label (config-type-error-field condition))
          (config-type-error-expected condition)
          (config-type-error-value condition)))

(defmethod config-error-message ((condition config-missing-field))
  "The report for CONDITION, naming the required field that is absent."
  (format nil "required configuration field ~a is absent"
          (%field-label (config-missing-field-name condition))))
