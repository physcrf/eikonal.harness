;;;; config.lisp --- schema objects and typed views
;;;;
;;;; I4 of docs/native-architecture.md: configuration is a schema object plus a
;;;; CLOS instance.  A field knows its name, type, default, and whether it is
;;;; required; CONFIG-FROM-PLIST validates the whole plist before constructing
;;;; anything, so a bad composition fails with the field named rather than a
;;;; half-initialized object.
;;;;
;;;; This is the typed-configuration layer over the native schema model in
;;;; SCHEMA.LISP.  It deliberately does not reproduce an open type registry: a
;;;; new field type is a clause in %TYPE-OK-P, not a runtime extension point,
;;;; until a consumer needs one (docs/decision-protocols.md's rule, applied to
;;;; config).

(in-package #:eikonal.harness.native.config)

(defclass config-field ()
  ((name :initarg :name :reader config-field-name)
   (type :initarg :type :initform t :reader config-field-type)
   (default :initarg :default :initform nil :reader config-field-default)
   (required-p :initarg :required-p :initform nil :reader config-field-required-p)
   (documentation :initarg :documentation :initform nil
                  :reader config-field-documentation))
  (:documentation "One declared field of a configuration schema."))

(defclass config-schema ()
  ((name :initarg :name :reader config-schema-name)
   (fields :initarg :fields :initform '() :reader config-schema-fields))
  (:documentation "The ordered field list a configuration class accepts."))

(defun %same-name-p (left right)
  (string-equal (symbol-name left) (symbol-name right)))

(defun %type-ok-p (type value)
  "Whether VALUE satisfies TYPE, where TYPE is a type specifier or (:MEMBER ...)."
  (cond ((eq type t) t)
        ((and (consp type) (eq (first type) :member))
         (member value (rest type) :test #'equal))
        ((eq type :boolean) (member value '(t nil)))
        ((eq type :keyword) (keywordp value))
        ((eq type :string) (stringp value))
        ((eq type :pathname) (pathnamep value))
        ((eq type :list) (listp value))
        ((eq type :function) (functionp value))
        ((eq type :number) (numberp value))
        ((eq type :real) (realp value))
        ((eq type :positive-integer) (and (integerp value) (plusp value)))
        ((eq type :non-negative-integer) (and (integerp value) (not (minusp value))))
        ((symbolp type) (typep value type))
        ((functionp type) (funcall type value))
        (t (error "unsupported configuration type ~s" type))))

(defun %type-name (type)
  (if (and (consp type) (eq (first type) :member))
      (format nil "one of ~{~s~^, ~}" (rest type))
      (string-downcase (string type))))

(defun config-from-plist (schema class plist)
  "Construct CLASS from PLIST, validated against SCHEMA.

Every stated key must name a field; every field must be stated or have a default
(or be non-required); every value must satisfy its field type.  The first failure
signals before any instance exists."
  (let ((fields (config-schema-fields schema))
        (stated '()))
    (loop for (key value) on plist by #'cddr
          do (let ((field (find key fields :test #'%same-name-p :key #'config-field-name)))
               (unless field
                 (error 'config-unknown-field :name key))
               (unless (%type-ok-p (config-field-type field) value)
                 (error 'config-type-error
                        :field (config-field-name field)
                        :value value
                        :expected (%type-name (config-field-type field))))
               (push (cons field value) stated)))
    (let ((initargs '()))
      (dolist (field fields)
        (let ((entry (assoc field stated)))
          (cond (entry
                 (push (config-field-name field) initargs)
                 (push (cdr entry) initargs))
                ((config-field-required-p field)
                 (error 'config-missing-field :name (config-field-name field)))
                (t
                 (push (config-field-name field) initargs)
                 (push (config-field-default field) initargs)))))
      (apply #'make-instance class
             (loop for (name value) on (nreverse initargs) by #'cddr
                   append (list (intern (symbol-name name) :keyword) value))))))

(defun make-config-schema (name specs)
  "Build the CONFIG-SCHEMA named NAME from SPECS, the DEFCONFIG field forms.

A spec is `(SLOT &key type default required documentation)'."
  (make-instance
   'config-schema
   :name name
   :fields
   (mapcar (lambda (spec)
             (destructuring-bind (slot &key (type t) (default nil default-p)
                                       (required nil) (documentation nil))
                 spec
               (when (and required default-p)
                 (error "configuration field ~s cannot be both required and defaulted"
                        slot))
               (make-instance 'config-field
                              :name slot
                              :type type
                              :default default
                              :required-p (and required t)
                              :documentation documentation)))
           specs)))
