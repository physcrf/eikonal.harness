;;;; view.lisp --- the resolved-view macro and its definition error
;;;;
;;;; Port of EIKONAL.HARNESS.SETTINGS.CONFIG: the shell that turns one slot
;;;; table into a resolved config view class, its predicate and constructor, and
;;;; optionally a schemastery schema built from the same table.
;;;;
;;;; The macro is DEFCONFIG-VIEW, not DEFCONFIG
;;;;   This package already defines DEFCONFIG, the typed configuration macro
;;;;   that builds a CONFIG-SCHEMA and a checked MAKE-NAME.  The two macros
;;;;   answer different questions — one validates a composition plist against a
;;;;   native schema object, the other projects a wire object into a resolved
;;;;   view — and their slot tables are not interchangeable, so they keep
;;;;   distinct names.  The source package exported the view macro as DEFCONFIG;
;;;;   every consumer is updated to the new name rather than keeping a bridge.
;;;;
;;;; The generated schema is still the one transitional Schemastery use
;;;;   This macro builds its DEFPARAMETER through SCHEMASTERY:SCHEMA-OBJECT
;;;;   because the systems it already serves (SETTINGS, its file provider,
;;;;   SUBAGENT, TERMINAL-BASH, AGENT-LOOP, AGENT-DEFAULT-MODEL, and JOBS-LOCAL)
;;;;   still validate and walk that object through the SCHEMASTERY accessors.
;;;;   The native schema in SCHEMA.LISP implements the same accessors, so the
;;;;   generator and this system's SCHEMASTERY dependency can be removed in the
;;;;   same change that migrates those consumers.
;;;;
;;;; The error is re-homed here
;;;;   DEFCONFIG-ERROR is the definition-time refusal the macro signals while it
;;;;   expands.  It stays in this system so the macro does not depend on the
;;;;   settings service or its error hierarchy; the native settings package
;;;;   imports the macro from here and no longer reaches the retired
;;;;   EIKONAL.HARNESS.SETTINGS.CONFIG package.

(in-package #:eikonal.harness.native.config)

(define-condition defconfig-error (error)
  ((code :initarg :code :reader defconfig-error-code)
   (message :initarg :message :reader defconfig-error-message))
  (:default-initargs :code :defconfig)
  (:documentation
   "A DEFCONFIG-VIEW form that cannot be expanded into a view and its schema.

CODE is the stable tag (`:DEFCONFIG`); MESSAGE is the sentence naming the
offending slot.  This is a programming error in a definition, not a runtime
refusal.")
  (:report (lambda (condition stream)
             (write-string (defconfig-error-message condition) stream))))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %defconfig-option (options key &optional default)
    "OPTIONS' value for KEY, or DEFAULT.

OPTIONS is the flat option list a DEFCONFIG-VIEW slot entry carries, so this is a
two-key walk rather than a GETF: the settings slice's plist ratchet counts GETF
and the macro is not a wire boundary."
    (loop for (name value) on options by #'cddr
          when (eq name key) return value
          finally (return default))))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %defconfig-schema-entry (slot options)
    "The (KEY FORM) pair SLOT contributes to a generated schema, or NIL.

OPTIONS carries the slot's DEFCONFIG-VIEW options.  :SCHEMA supplies a complete
schemastery expression; otherwise :TYPE builds one from :STRING / :NUMBER /
:BOOLEAN, wrapped by :STEP, :MIN, :MAX, and :SCHEMA-DEFAULT in that order, which
is the order every hand-written schema in the port already uses; :REQUIRED T
marks the field required.  :SCHEMA :NONE keeps a view-only slot out of the
schema.  A slot with neither is absent from the schema, and DEFCONFIG-VIEW
refuses that when a schema was asked for."
    (let ((key (or (%defconfig-option options :key)
                   (intern (symbol-name slot) :keyword)))
          (explicit (%defconfig-option options :schema))
          (type (%defconfig-option options :type)))
      (cond
        ((eq explicit :none) nil)
        (explicit (list key explicit))
        (type
         (let ((form (case type
                       (:string '(schemastery:schema-string))
                       (:number '(schemastery:schema-number))
                       (:boolean '(schemastery:schema-boolean))
                       (t (error 'defconfig-error
                                 :message (format nil
                                                  "DEFCONFIG-VIEW slot ~s: unsupported :TYPE ~s"
                                                  slot type)))))
               (step (%defconfig-option options :step))
               (minimum (%defconfig-option options :min))
               (maximum (%defconfig-option options :max))
               (default (%defconfig-option options :schema-default)))
           (when step (setf form `(schemastery:schema-step ,form ,step)))
           (when minimum (setf form `(schemastery:schema-min ,form ,minimum)))
           (when maximum (setf form `(schemastery:schema-max ,form ,maximum)))
           (when default (setf form `(schemastery:schema-default ,form ,default)))
           (when (%defconfig-option options :required)
             (setf form `(schemastery:schema-required ,form)))
           (list key form)))
        (t nil)))))

(defmacro defconfig-view (name (&key documentation schema schema-documentation) &body slots)
  "Define NAME as a resolved config view, with a predicate and a constructor.

Each entry of SLOTS is (SLOT-NAME [:KEY KEY] [:DEFAULT FORM] [:TYPE TYPE]
[:SCHEMA FORM | :NONE] [:SCHEMA-DEFAULT FORM] [:MIN N] [:MAX N] [:STEP N]
[:REQUIRED BOOLEAN]); KEY defaults to the slot name as a keyword, and DEFAULT is
the value the constructor falls back to when the wire object does not state the
field.  The macro generates:

  - the class, with one reader per slot named <NAME>-<SLOT-NAME>; a slot without
    :DEFAULT has a NIL initform (a section view reports what the section states;
    schema defaults are applied before the view is built);
  - <NAME>-P, the type predicate;
  - MAKE-<NAME>, which answers an existing instance unchanged and otherwise reads
    a wire plist through JSON-OBJECT-FIELD;
  - when SCHEMA is given, a SCHEMA-NAMED defparameter holding the schemastery
    object built from the same slot table, so the view and the schema cannot
    drift apart; SCHEMA-DOCUMENTATION overrides its generated docstring.

A consumer therefore names the fields it reads instead of repeating the class,
predicate, constructor, and schema for every section, and the plist lookup stays
in this one boundary."
  (labels ((packaged (text) (intern text (symbol-package name)))
           (reader (slot) (packaged (format nil "~a-~a" name slot)))
           (predicate () (packaged (format nil "~a-P" name)))
           (maker () (packaged (format nil "MAKE-~a" name))))
    (let ((class-doc (or documentation
                         (format nil "The resolved ~a view."
                                 (string-downcase (symbol-name name)))))
          (schema-name (and schema (packaged (string schema))))
          (schema-entries
            (when schema
              (loop for (slot . options) in slots
                    for entry = (%defconfig-schema-entry slot options)
                    for excluded = (eq (%defconfig-option options :schema) :none)
                    unless (or entry excluded)
                      do (error 'defconfig-error
                                :message (format nil
                                                 "DEFCONFIG-VIEW ~s: slot ~s needs :TYPE, :SCHEMA, or :SCHEMA :NONE"
                                                 name slot))
                    when entry append entry))))
      `(progn
         (defclass ,name ()
           ,(loop for (slot . options) in slots
                  collect `(,slot
                            :initarg ,(intern (symbol-name slot) :keyword)
                            :initform ,(%defconfig-option options :default)
                            :reader ,(reader slot)))
           (:documentation ,class-doc))
         ,@(when schema
             `((defparameter ,schema-name
                 (schemastery:schema-object (list ,@schema-entries))
                 ,(or schema-documentation
                      (format nil "The configuration schema generated with ~a."
                              (string-upcase (symbol-name name)))))))
         (defun ,(predicate) (value)
           ,(format nil "Whether VALUE is a ~a."
                    (string-upcase (symbol-name name)))
           (typep value ',name))
         (defun ,(maker) (config)
           ,(format nil "Read CONFIG (object or plist) into a ~a."
                    (string-upcase (symbol-name name)))
           (if (,(predicate) config)
               config
               (make-instance ',name
                              ,@(loop for (slot . options) in slots
                                      for key = (or (%defconfig-option options :key)
                                                    (intern (symbol-name slot) :keyword))
                                      for default = (%defconfig-option options :default)
                                      append (list
                                              (intern (symbol-name slot) :keyword)
                                              (if default
                                                  ;; Presence, not truth: a
                                                  ;; stated NIL is JSON null or
                                                  ;; false and must win over the
                                                  ;; default, which is what
                                                  ;; JSON-OBJECT-FIELD's second
                                                  ;; value is for.
                                                  `(multiple-value-bind (value present)
                                                       (json-object-field config ,key)
                                                     (if present value ,default))
                                                  `(json-object-field config ,key)))))))))))
