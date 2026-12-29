;;;; defconfig.lisp --- the definition-surface macro
;;;;
;;;; DEFCONFIG is the only macro in this system, and it exists for the same
;;;; reason DEFINE-SERVICE does: one declaration should produce the class, the
;;;; schema, and the checked constructor together, so they cannot drift.

(in-package #:eikonal.harness.native.config)

(defun %validate-slot-specs (name body)
  "Refuse a malformed slot spec at macroexpansion time.

A spec is `(SLOT &key type default required schema documentation)'.  The schema builder
would eventually signal on some of these, but only when the file loads; a slot
with an odd option list can otherwise expand into a class whose schema silently
drops the trailing value."
  (dolist (spec body)
    (unless (and (consp spec) (symbolp (first spec)))
      (error "DEFCONFIG ~s: each slot spec must be (SLOT . OPTIONS); got ~s"
             name spec))
    (let ((options (rest spec)))
      (unless (evenp (length options))
        (error "DEFCONFIG ~s: slot ~s has an odd option list"
               name (first spec)))
      (loop for (key value) on options by #'cddr
            unless (member key '(:type :default :required :schema :documentation))
              do (error "DEFCONFIG ~s: unknown option ~s for slot ~s"
                        name key (first spec)))
      (when (and (getf options :required) (member :default options))
        (error "DEFCONFIG ~s: slot ~s is both :REQUIRED and :DEFAULT"
               name (first spec)))))
  body)

(defmacro defconfig (name &body specs)
  "Define NAME as a configuration class, its schemas, and MAKE-NAME.

Each SPEC is `(SLOT &key type default required schema documentation)'.  A slot
with no DEFAULT and no REQUIRED may be omitted; a REQUIRED slot must be stated; a
field cannot be both.

The macro generates NAME-SCHEMA, the typed CONFIG-SCHEMA, and NAME-NATIVE-SCHEMA,
the native schema projected from the same fields.  The native schema derives each
field's type, default, and requiredness; a slot with :SCHEMA replaces that
field's projection with the given native schema form, and :SCHEMA :NONE leaves
the field out of it.  :SCHEMA does not change typed validation, which still uses
:TYPE, :DEFAULT, and :REQUIRED.

MAKE-NAME takes one plist whose keys may be keywords or symbols: they are matched
by name, so `:max-items' and `'max-items' are the same field.

    (defconfig todo-config
      ((max-items :type :positive-integer :default 100
                  :documentation \"How many items a call may keep.\")))

    (make-todo-config '(:max-items 5))   ; => TODO-CONFIG
    (todo-config-max-items ...)          ; => 5"
  (let ((body (if (and (= 1 (length specs))
                       (consp (first specs))
                       (consp (first (first specs))))
                  (first specs)
                  specs)))
    (%validate-slot-specs name body)
    (let* ((package (symbol-package name))
           (class-name (symbol-name name))
           (reader (lambda (slot)
                     (intern (format nil "~A-~A" class-name (symbol-name slot))
                             package)))
           (maker (intern (format nil "MAKE-~A" class-name) package))
           (schema (intern (format nil "~A-SCHEMA" class-name) package))
           (native-schema (intern (format nil "~A-NATIVE-SCHEMA" class-name) package))
           (overrides
             (loop for spec in body
                   for options = (rest spec)
                   for schema-form = (loop for (key value) on options by #'cddr
                                           when (eq key :schema) return value)
                   when schema-form
                     append (list
                             `(cons ,(intern (symbol-name (first spec)) :keyword)
                                    ,schema-form))))
           (slots
             (loop for spec in body
                   for slot = (first spec)
                   for options = (rest spec)
                   collect `(,slot
                             :initarg ,(intern (symbol-name slot) :keyword)
                             :reader ,(funcall reader slot)
                             ,@(when (getf options :documentation)
                                 `(:documentation ,(getf options :documentation)))))))
      `(progn
         (defclass ,name () ,slots)
         (defparameter ,schema (make-config-schema ',name ',body)
           ,(format nil "The schema DEFCONFIG generated for ~a." name))
         (defparameter ,native-schema
           (config-schema->schema ,schema
                                   ,@(when overrides `((list ,@overrides))))
           ,(format nil "The native schema DEFCONFIG projected for ~a." name))
         (defun ,maker (plist)
           ,(format nil "Construct a ~a from PLIST, validated by its schema." name)
           (config-from-plist ,schema ',name plist))
         ',name))))
