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
   (default-p :initarg :default-p :initform nil :reader config-field-default-p)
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

(defgeneric config-option (config key)
  (:documentation
   "Read the configuration option KEY from CONFIG.

CONFIG is a configuration plist or a DEFCONFIG instance.  A plist answers GETF;
a configuration class supplies a method that reads its declared fields and,
when it has one, its composition plist.")
  (:method ((config list) key)
    (getf config key)))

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

A spec is `(SLOT &key type default required schema documentation)'."
  (make-instance
   'config-schema
   :name name
   :fields
   (mapcar (lambda (spec)
             (destructuring-bind (slot &key (type t) (default nil default-p)
                                       (required nil) (schema nil)
                                       (documentation nil))
                 spec
               (declare (ignore schema))
               (when (and required default-p)
                 (error "configuration field ~s cannot be both required and defaulted"
                        slot))
               (make-instance 'config-field
                              :name slot
                              :type type
                              :default default
                              :default-p (and default-p t)
                              :required-p (and required t)
                              :documentation documentation)))
           specs)))

(defun %config-type-schema (type)
  "Answer the native schema for TYPE, one typed configuration field's type.

The primitive specifiers map onto the native resolvers, a `(:member ...)' type
becomes a union of constants, and every other specifier, including a deftype
such as a `satisfies' predicate, becomes an instance check.  A predicate
function has no native counterpart: the native schema model checks type
specifiers and classes, not arbitrary functions."
  (cond
    ((eq type t) (schema-any))
    ((and (consp type) (eq (first type) :member))
     (let ((members (rest type)))
       (cond ((null members) (schema-any))
             ((null (cdr members)) (schema-const (first members)))
             (t (schema-union (mapcar #'schema-const members))))))
    ((eq type :boolean) (schema-boolean))
    ((eq type :string) (schema-string))
    ((eq type :number) (schema-number))
    ((eq type :function) (schema-function))
    ((eq type :positive-integer)
     (schema-min (schema-step (schema-number) 1) 1))
    ((eq type :non-negative-integer)
     (schema-min (schema-step (schema-number) 1) 0))
    ;; The remaining keyword spellings name CL types whose keyword is not the
    ;; symbol TYPEP accepts, so the native instance check gets the CL name.
    ((eq type :keyword) (schema-is 'keyword))
    ((eq type :list) (schema-is 'list))
    ((eq type :pathname) (schema-is 'pathname))
    ((eq type :real) (schema-is 'real))
    ((functionp type)
     (error "configuration type ~s is a predicate with no native schema" type))
    ((keywordp type)
     (error "configuration type ~s has no native schema" type))
    (t (schema-is type))))

(defun %config-field-schema (field)
  "Answer the native schema of one typed configuration FIELD."
  (let ((schema (%config-type-schema (config-field-type field))))
    (when (config-field-default-p field)
      (setf schema (schema-default schema (config-field-default field))))
    (when (config-field-required-p field)
      (setf schema (schema-required schema)))
    schema))

(defun config-schema->schema (schema &optional overrides)
  "Answer the native schema describing SCHEMA's fields.

SCHEMA is a CONFIG-SCHEMA built by DEFCONFIG.  This is the projection a consumer
that takes a native schema object needs, such as the settings seam: the fields
keep their names, types, defaults, and requiredness.  A consumer describes and
resolves data through the native schema accessors and SCHEMA-RESOLVE, which the
typed configuration model does not implement.

OVERRIDES is an alist keyed by field keyword whose values replace the derived
projection of that field.  A value of :NONE leaves the field out of the native
schema, for a field a schema consumer must not see."
  (schema-object
   (loop for field in (config-schema-fields schema)
         for key = (intern (symbol-name (config-field-name field)) :keyword)
         for override = (assoc key overrides)
         for projected = (cond ((null override) (%config-field-schema field))
                               ((eq (cdr override) :none) nil)
                               (t (cdr override)))
         when projected
           append (list key projected))))
