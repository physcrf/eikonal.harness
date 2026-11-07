;;;; types.lisp --- the namespace grammar and the data a surface reads
;;;;
;;;; Port of `packages/settings/settings/src/types.ts` and the vocabulary half of
;;;; `src/index.ts`.
;;;;
;;;; A TypeScript interface has no runtime presence, so each shape is a plist
;;;; here and the accessors below are what a reader uses in place of the
;;;; original's property reads.  The shapes are:
;;;;
;;;;   descriptor  (:ns "ui-theme" :schema … :value … :revision 0
;;;;                :base … :user … :applies :live :secrets …)
;;;;   path op     (:op :set :path #(:retry :attempts) :value 5)
;;;;               (:op :unset :path #(:reasoning))
;;;;   redacted    (:value … :secrets #((:path #(:api-key) :set t)))
;;;;
;;;; Three notes on the shapes.
;;;;
;;;; An `applies` and an `op` are keywords.  `'live' | 'restart'` and
;;;; `'set' | 'unset'` are closed unions, and every closed union tag in this port
;;;; is a keyword.
;;;;
;;;; A descriptor's `:base` and `:user` members are present only when the
;;;; original would have stated them: the composition base when the registrant
;;;; declared one, and the raw user layer when the document holds a section for
;;;; the namespace.  A caller that needs the difference between "absent" and
;;;; "stated as nothing" asks with MEMBER, the way the original asks with
;;;; `undefined`.
;;;;
;;;; A path segment is the key itself — a keyword for an object property or a
;;;; dictionary entry, a string for an array index.  The original renders every
;;;; segment as a string because a JavaScript object key is always one; a plist
;;;; key is a symbol, and a path that could not be handed back to
;;;; SETTINGS-MUTATE would be a path a surface cannot use.
;;;;
;;;; Two declarations of `types.ts` are not here.  `SettingsNamespaceView` and
;;;; `SettingsDescribeValue` are the Remote read-half views, consumed only by the
;;;; api layer this port does not have; `describe` already answers the same facts
;;;; as descriptors.

(in-package #:eikonal.harness.settings.settings)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %defconfig-option (options key &optional default)
    "OPTIONS' value for KEY, or DEFAULT.

OPTIONS is the flat option list a DEFCONFIG slot entry carries, so this is a
two-key walk rather than a GETF: the settings slice's plist ratchet counts GETF
and the macro is not a wire boundary."
    (loop for (name value) on options by #'cddr
          when (eq name key) return value
          finally (return default))))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %defconfig-schema-entry (slot options)
    "The (KEY FORM) pair SLOT contributes to a generated schema, or NIL.

OPTIONS carries the slot's DEFCONFIG options.  :SCHEMA supplies a complete
schemastery expression; otherwise :TYPE builds one from :STRING / :NUMBER /
:BOOLEAN, wrapped by :STEP, :MIN, :MAX, and :SCHEMA-DEFAULT in that order, which
is the order every hand-written schema in the port already uses; :REQUIRED T
marks the field required.  :SCHEMA :NONE keeps a view-only slot out of the schema.
A slot with neither is absent from the schema, and DEFCONFIG refuses that when a
schema was asked for."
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
                                                  "DEFCONFIG slot ~s: unsupported :TYPE ~s"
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

(defmacro defconfig (name (&key documentation schema schema-documentation) &body slots)
  "Define NAME as a resolved config view, with a predicate and a constructor.

Each entry of SLOTS is (SLOT-NAME [:KEY KEY] [:DEFAULT FORM] [:TYPE TYPE]
[:SCHEMA FORM | :NONE] [:SCHEMA-DEFAULT FORM] [:MIN N] [:MAX N] [:STEP N]
[:REQUIRED BOOLEAN]); KEY defaults
to the slot name as a keyword, and DEFAULT is the value the constructor falls
back to when the wire object does not state the field.  The macro generates:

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
                                                 "DEFCONFIG ~s: slot ~s needs :TYPE, :SCHEMA, or :SCHEMA :NONE"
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
                                                  `(or (json-object-field config ,key)
                                                       ,default)
                                                  `(json-object-field config ,key)))))))))))

;;; ---------------------------------------------------------------------------
;;; The namespace grammar
;;; ---------------------------------------------------------------------------

(defparameter +namespace-pattern-source+ "^[a-z][a-z0-9-]*$"
  "What a settings namespace may look like.

A regular expression rather than a character walk because it is the original's
own named pattern, and because SETTINGS-NAMESPACE-P asks the same question of a
name that arrived from somewhere else.")

(defparameter +namespace-pattern+ (cl-ppcre:create-scanner +namespace-pattern-source+)
  "The compiled `+NAMESPACE-PATTERN-SOURCE+`.

A DEFPARAMETER rather than a DEFCONSTANT because a compiled scanner is a
structure, which cannot be re-established by an EQL comparison on reload.")

(defun settings-namespace-p (value)
  "Return T when VALUE could name a settings namespace."
  (and (stringp value)
       (not (null (cl-ppcre:scan +namespace-pattern+ value)))))

(defun parse-settings-namespace (value)
  "Return VALUE as a namespace, refusing anything but a lowercase hyphenated word.

The namespace stays a string.  It is the key a section is stored under and the
name a user sees in a settings document, which the original types as a branded
string; the brand itself is a compile-time cast and is not ported."
  (unless (settings-namespace-p value)
    (error 'simple-type-error
           :datum value
           :expected-type `(satisfies settings-namespace-p)
           :format-control "settings namespace ~s must match ~a"
           :format-arguments (list value +namespace-pattern-source+)))
  value)

;;; ---------------------------------------------------------------------------
;;; A refused write
;;; ---------------------------------------------------------------------------

(defparameter +settings-conflict-code+ "SETTINGS_CONFLICT"
  "Stable machine code for a write refused because the namespace moved.

A wire layer maps this to its own taxonomy, which is why it is a code rather than
a condition type alone.")

(define-condition settings-conflict-error (error)
  ((namespace :initarg :namespace :reader settings-conflict-error-namespace)
   (expected :initarg :expected :reader settings-conflict-error-expected)
   (actual :initarg :actual :reader settings-conflict-error-actual))
  (:documentation
   "A write refused because the namespace moved since the caller read it.

The serialized write queue orders writes; it cannot tell a fresh writer from one
holding a stale snapshot, which is what this reports.")
  (:report
   (lambda (condition stream)
     (format stream "settings namespace ~s changed since it was read (expected revision ~d, now ~d)"
             (settings-conflict-error-namespace condition)
             (settings-conflict-error-expected condition)
             (settings-conflict-error-actual condition)))))

(defun settings-conflict-error-code (condition)
  "The stable machine code of CONDITION, which is always SETTINGS_CONFLICT.

A reader rather than a slot because the original carries it as a class field: it
is a property of the condition type, not of one refusal."
  (declare (ignore condition))
  +settings-conflict-code+)

;;; ---------------------------------------------------------------------------
;;; One registered namespace
;;; ---------------------------------------------------------------------------

(defun settings-descriptor-ns (descriptor)
  "The registered namespace DESCRIPTOR describes."
  (object-field descriptor :ns))

(defun settings-descriptor-schema (descriptor)
  "DESCRIPTOR's serialized schemastery schema.

The value is the uid-and-refs envelope SCHEMA-TO-JSON produces, which is the
shape a schema-driven form rebuilds from."
  (object-field descriptor :schema))

(defun settings-descriptor-value (descriptor)
  "DESCRIPTOR's current resolved value.

This is the schema's own output, so an empty object inside it is the NIL
schemastery spells one with; see OBJECT.LISP for why the two models differ."
  (object-field descriptor :value))

(defun settings-descriptor-revision (descriptor)
  "The monotonic revision of the raw user section DESCRIPTOR was read at.

Send it back as EXPECTED-REVISION on a write to refuse a stale one."
  (object-field descriptor :revision))

(defun settings-descriptor-base (descriptor)
  "The registrant's composition base layer, detached, when one was declared.

Absent from the plist when none was, which MEMBER answers."
  (object-field descriptor :base))

(defun settings-descriptor-user (descriptor)
  "The raw user section from the stored document, detached.

A member's presence here is what marks it user-overridden.  Absent from the plist
when the document states no section for the namespace."
  (object-field descriptor :user))

(defun settings-descriptor-applies (descriptor)
  "The owner's declared effect timing, :LIVE or :RESTART."
  (object-field descriptor :applies))

(defun settings-descriptor-secrets (descriptor)
  "The schema-declared secret positions, present only under `:redact-secrets`."
  (object-field descriptor :secrets))

;;; ---------------------------------------------------------------------------
;;; One path-addressed edit
;;; ---------------------------------------------------------------------------

(defun settings-path-op-kind (op)
  "The kind of OP, :SET or :UNSET."
  (object-field op :op))

(defun settings-path-op-path (op)
  "The path OP addresses, as a vector of keys.

The empty path addresses the section itself."
  (object-field op :path))

(defun settings-path-op-value (op)
  "The value OP writes at its path, which only a :SET op carries."
  (object-field op :value))

;;; ---------------------------------------------------------------------------
;;; Structural secret redaction
;;; ---------------------------------------------------------------------------

(defun redacted-value-value (redacted)
  "The detached value REDACTED describes, with every secret field absent."
  (object-field redacted :value))

(defun redacted-value-secrets (redacted)
  "Every reachable secret position REDACTED records, as a vector."
  (object-field redacted :secrets))

(defun redacted-secret-path (secret)
  "The path from the section root to the removed field."
  (object-field secret :path))

(defun redacted-secret-set (secret)
  "Whether the field held a value before redaction."
  (object-field secret :set))

;;; ---------------------------------------------------------------------------
;;; Registration options
;;; ---------------------------------------------------------------------------

(defclass settings-options ()
  ((base :initarg :base :initform nil :reader settings-options-base)
   (base-present-p :initarg :base-present-p :initform nil
                   :reader settings-options-base-present-p)
   (applies :initarg :applies :initform nil :reader settings-options-applies)
   (validate :initarg :validate :initform nil :reader settings-options-validate)
   (redact-secrets :initarg :redact-secrets :initform nil
                   :reader settings-options-redact-secrets))
  (:documentation
   "The options SETTINGS-REGISTER and SETTINGS-DESCRIBE read, as an object.

The registrant still passes a plist at the service seam; MAKE-SETTINGS-OPTIONS is
the one place that reads it.  BASE-PRESENT-P keeps `:base nil' distinguishable
from an absent base, which the registration stores."))

(defun settings-options-p (value)
  "Whether VALUE is a SETTINGS-OPTIONS."
  (typep value 'settings-options))

(defun make-settings-options (options)
  "Read OPTIONS (object or plist) into a SETTINGS-OPTIONS."
  (if (settings-options-p options)
      options
      (make-instance 'settings-options
                     :base (and options (object-field options :base))
                     :base-present-p (and options (not (null (member :base options))))
                     :applies (and options (object-field options :applies))
                     :validate (and options (object-field options :validate))
                     :redact-secrets (and options
                                          (eq (object-field options :redact-secrets) t)))))

;;; ---------------------------------------------------------------------------
;;; Section-installation hooks
;;; ---------------------------------------------------------------------------

(defconfig settings-hooks
    (:documentation
     "The callbacks SETTINGS-INSTALL-SECTION drives, as an object.

SET-SOURCE receives a thunk answering the currently authoritative value;
ON-CHANGE re-judges whatever the consumer derived from it; VALIDATE is the
section check passed through to SETTINGS-REGISTER.")
  (set-source)
  (on-change)
  (validate))

;;; ---------------------------------------------------------------------------
;;; Resolved configuration
;;; ---------------------------------------------------------------------------

(defclass resolved-config ()
  ((value :initarg :value :initform nil :reader resolved-config-value)
   (raw :initarg :raw :initform nil :reader resolved-config-raw))
  (:documentation
   "One namespace's resolved configuration, as an object.

VALUE is the schema's own output — defaults, composition base, then user layer —
and RAW is the value this object was read from when it came off the wire.  The
document codec stays in OBJECT.LISP; this object is what a consumer that has
already resolved a namespace holds, so it can ask for a section without knowing
which layer answered."))

(defun resolved-config-p (value)
  "Whether VALUE is a RESOLVED-CONFIG."
  (typep value 'resolved-config))

(defun make-resolved-config (value)
  "Read VALUE (object or plist) into a RESOLVED-CONFIG."
  (if (resolved-config-p value)
      value
      (make-instance 'resolved-config :value value :raw value)))

(defun resolved-config-field (config key)
  "Return two values: KEY's value in CONFIG, and whether CONFIG states one."
  (let ((config (make-resolved-config config)))
    (object-field (resolved-config-value config) key)))

;;; ---------------------------------------------------------------------------
;;; Resolved section views
;;; ---------------------------------------------------------------------------
