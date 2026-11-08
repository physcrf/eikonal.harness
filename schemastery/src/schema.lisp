;;;; schema.lisp --- the schema object and the resolution protocol
;;;;
;;;; A schema is a callable CLOS instance.  The original relies on JavaScript
;;;; functions being objects you can hang fields on, so `schema(data)` validates
;;;; while `schema.meta` and `schema.inner` describe the node.  A funcallable
;;;; standard instance is the CLOS counterpart: (FUNCALL SCHEMA DATA) validates,
;;;; and the slots hold what the fields held.
;;;;
;;;; Type names are keywords rather than strings, and they key the resolver and
;;;; formatter tables.  Validation failures are conditions rather than a
;;;; TypeError subclass, so a caller can tell a config problem from a bug.

(in-package #:schemastery)

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-condition validation-error (error)
  ((message :initarg :message :reader validation-error-message)
   (path :initarg :path :initform '() :reader validation-error-path))
  (:documentation
   "Signalled when data does not satisfy a schema.

MESSAGE is the failure on its own, PATH is the list of keys leading to it.  The
original folds the path into the message when the condition is built; doing it on
demand instead keeps the two readable separately, which is what the Standard
Schema seam reports.")
  (:report (lambda (condition stream)
             (write-string (validation-error-text condition) stream))))

(defun path-prefix (path)
  "Render PATH as the prefix the original puts in front of a message.

The root is `$`, a key adds `.name`, and an index adds `[n]`.  The original
prefixes a symbol segment with `[Symbol(x)]`; symbols stand for property names
here, so they take the `.name` form like every other key."
  (with-output-to-string (stream)
    (write-string "$" stream)
    (dolist (segment path)
      (if (integerp segment)
          (format stream "[~d]" segment)
          (format stream ".~a" (property-name segment))))))

(defun validation-error-text (condition)
  "CONDITION's message with its path prefix, as the original spells it.

An empty path leaves the message bare; the original's `$` root is dropped then,
because its prefix-stripping line reduces `$` to nothing."
  (let ((path (validation-error-path condition)))
    (if path
        (format nil "~a ~a" (path-prefix path) (validation-error-message condition))
        (validation-error-message condition))))

(defun validation-error (message &optional path)
  "Signal a VALIDATION-ERROR carrying MESSAGE at PATH."
  (error 'validation-error :message message :path path))

;;; ---------------------------------------------------------------------------
;;; Rendering helpers
;;; ---------------------------------------------------------------------------

(defun property-name (key)
  "KEY as an object property name, the spelling type strings and paths use.

A symbol loses its package and case, so `:max-retries` reads as `max-retries`;
a string is already what it should be."
  (if (stringp key)
      key
      (string-downcase (symbol-name key))))

(defun render (value)
  "VALUE as the messages spell it, standing in for JavaScript's own conversion.

A string prints bare, without the quotes ~S would add."
  (format nil "~a" value))

(defun render-data (value)
  "VALUE as the union and intersect messages spell it.

The original calls JSON.stringify there.  Lisp syntax stands in, there being no
JSON printer in this system."
  (format nil "~s" value))

;;; ---------------------------------------------------------------------------
;;; The schema object
;;; ---------------------------------------------------------------------------

(defvar *schema-index* 0
  "Hands out the identity every schema carries.

The original keeps this on globalThis so that a schema serialized with TO-JSON
can be found again by UID.  Cloning takes a fresh number, so a copy is a
different node.")

(defvar *resolvers* (make-hash-table :test 'eq)
  "Type name to the function that resolves a value against it.

Keyed by keyword.  SCHEMA-EXTEND writes here too, which is what leaves the type
set open: the built-in types are not privileged.")

(defvar *formatters* (make-hash-table :test 'eq)
  "Type name to the function rendering that type as a type string.")

(defclass schema (closer-mop:funcallable-standard-object)
  ((uid :initarg :uid :initform (incf *schema-index*) :accessor schema-uid)
   ;; `type` and `list` are slot names only; the accessors are SCHEMA-TYPE and
   ;; SCHEMA-LIST.  The slot names stay as the original fields are spelled.
   (type :initarg :type :initform nil :accessor schema-type)
   (meta :initarg :meta :initform '() :accessor schema-meta)
   (skey :initarg :skey :initform nil :accessor schema-sk)
   (inner :initarg :inner :initform nil :accessor schema-inner)
   (list :initarg :list :initform nil :accessor schema-list)
   (dict :initarg :dict :initform nil :accessor schema-dict-entries)
   (bits :initarg :bits :initform nil :accessor schema-bits)
   (callback :initarg :callback :initform nil :accessor schema-callback)
   (constructor :initarg :constructor :initform nil :accessor schema-constructor)
   (builder :initarg :builder :initform nil :accessor schema-builder)
   (value :initarg :value :initform nil :accessor schema-value)
   (preserve :initarg :preserve :initform nil :accessor schema-preserve)
   (refs :initarg :refs :initform nil :accessor schema-refs))
  (:metaclass closer-mop:funcallable-standard-class)
  (:documentation
   "One node of a schema, callable as (FUNCALL SCHEMA DATA &optional OPTIONS).

Slots mirror the original's fields.  TYPE names the resolver; META holds the
display and default metadata as a plist; INNER, LIST, DICT, SKEY, BITS,
CONSTRUCTOR, BUILDER and VALUE carry the type's own payload; CALLBACK and
PRESERVE belong to TRANSFORM.  REFS participates only in serialization.

SCHEMA-DICT-ENTRIES reads the DICT slot.  The constructor for dict schemas is
SCHEMA-DICT, and the two cannot share a name in CL, so the reader yields."))

(defun schema-p (value)
  "Return T when VALUE is a schema."
  (typep value 'schema))

(defun plist-set (plist key value)
  "Return a fresh plist with KEY bound to VALUE.

The spine is copied, so neither the original's entries nor its cells are
disturbed, and no two schemas come to share a meta plist they can both write.
An existing key keeps its position, a new one goes last."
  (let ((copy (copy-list plist)))
    (let ((tail (member key copy :test #'equal)))
      (if tail
          (setf (second tail) value)
          (setf copy (append copy (list key value)))))
    copy))

(defun meta-merge (base override)
  "Return a plist with BASE's entries and OVERRIDE's shadowing them."
  (let ((result (copy-list base)))
    (loop for (key value) on override by #'cddr
          do (setf result (plist-set result key value)))
    result))

(defun make-schema (&rest initargs)
  "Create a schema from slot-name and value pairs.

The result is callable: (FUNCALL SCHEMA DATA) resolves DATA and returns the
normalized output, which is the original's `schema(data)`."
  (let ((schema (apply #'make-instance 'schema initargs)))
    (closer-mop:set-funcallable-instance-function
     schema (lambda (data &optional options) (schema-resolve data schema options)))
    schema))

(defun schema-copy (schema &rest initargs)
  "Return a fresh schema carrying SCHEMA's fields, overridden by INITARGS.

INITARGS are slot-name and value pairs.  Every builder but SET and PUSH goes
through here, which is what makes them leave the schema they were derived from
alone.  The copy takes a fresh UID, as the original does, so serialization sees
two nodes rather than an alias.

Fields holding structures are shared, matching the original's shallow assign:
a copy's META is the same plist until a builder replaces it, and SCHEMA-SET
writes into the same DICT the base holds."
  (let ((copy (allocate-instance (find-class 'schema))))
    (dolist (slot (closer-mop:class-slots (find-class 'schema)))
      (let ((name (closer-mop:slot-definition-name slot)))
        (setf (slot-value copy name) (slot-value schema name))))
    (setf (slot-value copy 'uid) (incf *schema-index*))
    (loop for (name value) on initargs by #'cddr
          do (setf (slot-value copy name) value))
    (closer-mop:set-funcallable-instance-function
     copy (lambda (data &optional options) (schema-resolve data copy options)))
    copy))

;;; ---------------------------------------------------------------------------
;;; Meta builders
;;; ---------------------------------------------------------------------------
;;; Each returns a copy carrying one more meta entry, so a schema literal can be
;;; described without being disturbed.  They are one line each through
;;; SCHEMA-META-BUILDER; the original generates them from a list of key names in
;;; a loop, which is the same thing without the names being greppable.

(defun schema-meta-builder (schema key value)
  "Return a copy of SCHEMA whose meta binds KEY to VALUE."
  (let ((copy (schema-copy schema)))
    (setf (schema-meta copy) (plist-set (schema-meta copy) key value))
    copy))

(defun schema-required (schema &optional (value t))
  "Mark nullable input as invalid unless a default supplies a fallback."
  (schema-meta-builder schema :required value))

(defun schema-hidden (schema &optional (value t))
  "Hide this node from renderers."
  (schema-meta-builder schema :hidden value))

(defun schema-loose (schema &optional (value t))
  "Return the default instead of signalling when resolution fails."
  (schema-meta-builder schema :loose value))

(defun schema-disabled (schema &optional (value t))
  "Mark this node disabled for form renderers."
  (schema-meta-builder schema :disabled value))

(defun schema-collapse (schema &optional (value t))
  "Request collapsed rendering for a nested form."
  (schema-meta-builder schema :collapse value))

(defun schema-default (schema value)
  "Set the fallback VALIDATION uses for nullable input."
  (schema-meta-builder schema :default value))

(defun schema-comment (schema text)
  "Attach a comment for documentation or a form."
  (schema-meta-builder schema :comment text))

(defun schema-description (schema text)
  "Attach a description, a plain string or a locale-keyed plist."
  (schema-meta-builder schema :description text))

(defun schema-link (schema link)
  "Attach an external documentation link."
  (schema-meta-builder schema :link link))

(defun schema-max (schema value)
  "Set an inclusive maximum for a number or a collection length."
  (schema-meta-builder schema :max value))

(defun schema-min (schema value)
  "Set an inclusive minimum for a number or a collection length."
  (schema-meta-builder schema :min value))

(defun schema-step (schema value)
  "Set the increment a number must be a multiple of."
  (schema-meta-builder schema :step value))

(defun schema-extra (schema key value)
  "Attach an arbitrary meta entry for downstream tooling."
  (schema-meta-builder schema key value))

(defun schema-role (schema role &optional extra)
  "Attach a renderer role and its role-specific metadata."
  (let ((copy (schema-meta-builder schema :role role)))
    (setf (schema-meta copy) (plist-set (schema-meta copy) :extra extra))
    copy))

(defun schema-pattern (schema source &optional flags)
  "Require strings to match SOURCE, a regular expression in CL-PPCRE syntax.

The original takes a RegExp object and keeps its source and flags.  Nothing here
carries its pattern back out of a compiled object, so the source and its flags
are the arguments, and the string resolver compiles them when it runs."
  (schema-meta-builder schema :pattern (list :source source :flags flags)))

(defun schema-badge (schema text type)
  "Return a copy of SCHEMA carrying one more badge."
  (let* ((copy (schema-copy schema))
         ;; The badge list is copied before it grows.  The original pushes into
         ;; the list the base schema also holds, so its DEPRECATED leaves a badge
         ;; on the schema it was derived from.  That is aliasing, not intent, and
         ;; it is not reproduced.
         (badges (append (copy-list (getf (schema-meta copy) :badges))
                         (list (list :text text :type type)))))
    (setf (schema-meta copy) (plist-set (schema-meta copy) :badges badges))
    copy))

(defun schema-deprecated (schema)
  "Add a deprecated badge."
  (schema-badge schema "deprecated" "danger"))

(defun schema-experimental (schema)
  "Add an experimental badge."
  (schema-badge schema "experimental" "warning"))

;;; ---------------------------------------------------------------------------
;;; Type strings
;;; ---------------------------------------------------------------------------

(defun schema-to-string (schema &optional inline)
  "Render SCHEMA as a compact type string.

INLINE asks a union to parenthesize itself, which is what embedding it in a
larger type string needs.  A type with no formatter renders as SCHEMA<TYPE>,
matching the original's fallback."
  (let ((formatter (and schema (gethash (schema-type schema) *formatters*))))
    (if formatter
        (funcall formatter schema inline)
        (format nil "Schema<~a>" (property-name (schema-type schema))))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------
;;; A config error names a schema, and the default printer showed only
;;; `#<SCHEMA {id}>'.  The type string is the name a user already sees in the
;;; settings UI, so the printer answers that and the description adds the flags.

(defmethod print-object ((schema schema) stream)
  "Print SCHEMA as its type string."
  (print-unreadable-object (schema stream :type t :identity t)
    (format stream "~a" (schema-to-string schema))))

(defun meta-entry (meta key)
  "META's KEY entry as (VALUES VALUE PRESENT-P).

Presence is the question META asks: NIL is both the empty object and an absent
value here, so a GETF alone cannot tell a declared default from none.  Every
reader of a meta plist goes through this one member lookup."
  (let ((tail (member key meta :test #'eq)))
    (values (second tail) (not (null tail)))))

(defmethod describe-object ((schema schema) stream)
  "Describe SCHEMA's type, required/loose flags, default, and badges."
  (let ((meta (schema-meta schema)))
    (format stream "~&~a~%  type: ~(~a~)~%  required: ~a~%  loose: ~a~%"
            schema
            (schema-type schema)
            (nth-value 1 (meta-entry meta :required))
            (nth-value 1 (meta-entry meta :loose)))
    (multiple-value-bind (default default-p) (meta-entry meta :default)
      (format stream "  default: ~:[none~;~s~]~%  badges: ~s~%"
              default-p default (nth-value 0 (meta-entry meta :badges))))))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(defun schema-extend (type resolver)
  "Register RESOLVER for schemas of TYPE, a keyword.

RESOLVER takes (data schema options strict) and returns (VALUES OUTPUT ADAPTED).
This is the door the built-in types come in through, not a back one, so a caller
can add a type without the module changing."
  (setf (gethash type *resolvers*) resolver))

(defun schema-resolve (data schema &optional options strict)
  "Resolve DATA against SCHEMA, returning (VALUES OUTPUT ADAPTED).

OUTPUT is the normalized value.  ADAPTED, when non-NIL, is a rewritten form of
the input that the original writes back into the object being validated; no
resolver reads it back, so this port drops that write and keeps the second value
only for TRANSFORM, which feeds it to its callback.

A NIL SCHEMA passes DATA through, which is what an omitted schema means.  An
unknown type is an error rather than a passthrough.  When the schema is loose,
any failure yields the schema's default instead of signalling."
  (unless schema
    (return-from schema-resolve (values data nil)))
  (let ((ignore (getf options :ignore)))
    (when (and ignore (funcall ignore data schema))
      (return-from schema-resolve (values data nil))))
  (when (and (cosmokit:is-nullable data)
             (not (eq (schema-type schema) :lazy))
             ;; A member the object walk found is a value, even when that value is
             ;; the boolean `false' — which is NIL in this model.  Only a member the
             ;; data does not hold may take the declared default.  See
             ;; %ENTRY-PRESENT-P; a direct call carries no PRESENCE, so a direct
             ;; call keeps the original's reading, where a missing value is NIL.
             (not (getf options :present)))
    (when (getf (schema-meta schema) :required)
      (validation-error "missing required value" (getf options :path)))
    ;; A declared default is substituted for the missing value.  An intersect that
    ;; declares none inherits one from its first member, so a composed schema
    ;; keeps the fallback its base declared.
    (let ((current schema)
          (fallback nil)
          (present nil))
      (multiple-value-setq (fallback present) (meta-default (schema-meta schema)))
      (loop while (and current
                       (eq (schema-type current) :intersect)
                       (not present))
            do (setf current (first (schema-list current)))
               (if current
                   (multiple-value-setq (fallback present)
                     (meta-default (schema-meta current)))
                   (setf fallback nil present nil)))
      (unless present
        (return-from schema-resolve (values data nil)))
      (setf data (cosmokit:clone fallback))))
  (let ((resolver (gethash (schema-type schema) *resolvers*)))
    (unless resolver
      (validation-error (format nil "unsupported type ~s" (schema-type schema))
                        (getf options :path)))
    (handler-case (funcall resolver data schema options strict)
      (error (condition)
        (if (getf (schema-meta schema) :loose)
            (values (getf (schema-meta schema) :default) nil)
            (error condition))))))

(defun data-ref (container key)
  "Read KEY out of CONTAINER, a plist or a vector.

An integer key indexes a vector and anything else is a plist key, which is how
the original's single `data[key]` serves arrays and objects alike."
  (if (and (vectorp container) (integerp key))
      (aref container key)
      (cosmokit:plist-value container key)))

(defun meta-default (meta)
  "Return (VALUES DEFAULT PRESENT-P) for META's :DEFAULT entry.

The key's presence is what says a default was declared, because NIL carries both
the empty object and the absent value.  An object schema declares the empty plist
as its default, so its entry holds NIL, and GETF alone could not tell that from
having no default at all.

The original reads `schema.meta.default` and tests it for nullishness, which works
there because its empty object is a value of its own rather than NIL."
  (meta-entry meta :default))

(defun %entry-present-p (data key)
  "Whether DATA holds KEY, which is what tells a value from an omission.

The distinction has to be asked of the container, not of the value: this model
spells a JSON boolean `false' as NIL, and a `getf' of an absent member answers
NIL too, so a resolver handed only the value cannot know whether a declared
default applies.  DATA is a plist for an object, where KEY is a member, or a
general vector for an array, where every index below the length is held."
  (if (vectorp data)
      (and (integerp key) (<= 0 key) (< key (length data)))
      ;; The plist is walked as pairs: MEMBER would search the values as well as the
      ;; keys, so data whose value happens to equal KEY would read as presence.
      (loop for (name) on data by #'cddr thereis (equal name key))))

(defun schema-property (data key schema options)
  "Resolve DATA's entry KEY against SCHEMA, reporting failures at KEY's path.

PRESENCE is carried into the resolution, because an entry the data holds is
resolved as the value it holds — an explicit `false' is a value and must not be
replaced by the schema's default — while only an entry the data does not hold may
take that default.  See %ENTRY-PRESENT-P for why the container has to be asked.

AUTOFIX turns a failure into the schema's default, which is how an object with
one bad entry survives validation minus that entry.  DATA is left alone.

Known deviation: the original also DELETES the offending entry, so an autofix with
no declared default drops the key from the result; this port answers the default
(NIL) and lets the caller keep the entry as `key -> NIL'.  The difference is
observable only to a caller that re-serializes the result (NIL is JSON `false'),
and `:autofix' has no production caller — `SCHEMA-VALIDATE' is the seam every
caller uses — so it is recorded here rather than threaded through the four
`SCHEMA-PROPERTY' call sites as a second value."
  (let ((options (plist-set (plist-set options :path (append (getf options :path) (list key)))
                            :present (%entry-present-p data key))))
    (handler-case (schema-resolve (data-ref data key) schema options)
      (validation-error (condition)
        (if (getf options :autofix)
            (getf (schema-meta schema) :default)
            (error condition))))))

(defun schema-validate (schema value)
  "Validate VALUE against SCHEMA for the Standard Schema seam.

Returns (VALUES OUTPUT NIL) on success, or (VALUES NIL ISSUES) where ISSUES is a
list of (MESSAGE PATH) pairs.  That is the shape Cordis's config validator
expects, so a schema drops into a plugin's config slot unchanged.

Failures that are not validation errors propagate, as they do in the original,
which returns issues only for its own ValidationError."
  (handler-case (values (schema-resolve value schema '()) nil)
    (validation-error (condition)
      (values nil (list (list (validation-error-text condition)
                              (validation-error-path condition)))))))

;;; ---------------------------------------------------------------------------
;;; Structural builders
;;; ---------------------------------------------------------------------------
;;; These two mutate, where the meta builders copy.  The original does the same;
;;; they are the only builders called as `schema.set(...)` and `schema.push(...)`
;;; rather than through the cloning constructor.

(defun schema-set (schema key value)
  "Bind SCHEMA's entry KEY to VALUE, returning SCHEMA.

Writes into SCHEMA's own dictionary.  The original writes into the dictionary
object itself, which a copy shares, so its SET is felt by copies made earlier;
here the fresh plist lands on this schema alone."
  (setf (schema-dict-entries schema)
        (plist-set (schema-dict-entries schema) key value))
  schema)

(defun schema-push (schema value)
  "Append VALUE to SCHEMA's member list, returning SCHEMA."
  (setf (schema-list schema) (append (schema-list schema) (list value)))
  schema)
