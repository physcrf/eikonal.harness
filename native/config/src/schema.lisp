;;;; schema.lisp --- the native schema system
;;;;
;;;; This is the schema system the tree uses: the constructors, the meta builders,
;;;; and the two validation seams.  It is a plain CLOS model: a schema is a
;;;; callable object, a value object is a plist, an array is a vector, and JSON
;;;; null is the symbol `NULL'.  A consumer writes the bare operator names the
;;;; package exports.
;;;;
;;;; What is deliberately absent
;;;;
;;;;   The open type registry, the tuple and bitset types, the regular-expression
;;;;   and binary-buffer bearers, I18N, SIMPLIFY, and the SET/PUSH mutators have
;;;;   no caller in this tree.  A new kind is a clause in %RESOLVER-FOR, which is
;;;;   the policy CONFIG.LISP already states for configuration field types: the
;;;;   set stays closed until a consumer needs a member.  The absent features are
;;;;   listed in this system's test suite's documentation and in the migration
;;;;   report.
;;;;
;;;; Failure shape
;;;;
;;;;   RESOLVE signals VALIDATION-ERROR on the first refusal; VALIDATE catches
;;;;   that one condition and answers (VALUES NIL ISSUES), where an issue is
;;;;   (MESSAGE PATH), which is the Cordis config seam's shape.  SCHEMA-PARSE is
;;;;   the throwing spelling.  A caller that owns a configuration channel should
;;;;   turn the issues into VALIDATION-ERROR itself:
;;;;
;;;;     (multiple-value-bind (value issues) (schema-validate schema config)
;;;;       (when issues (error 'validation-error :issues issues))
;;;;       value)
;;;;
;;;;   That is exactly what the migrated services do.

(in-package #:eikonal.harness.native.config)

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-condition validation-error (error)
  ((message :initarg :message :initform nil :reader validation-error-message)
   (path :initarg :path :initform '() :reader validation-error-path)
   (issues :initarg :issues :initform nil :reader validation-error-issues))
  (:documentation
   "A value does not satisfy a schema.

MESSAGE and PATH are the single failure a resolver names.  ISSUES, when stated,
is a list of (MESSAGE PATH) pairs, the aggregate a configuration channel reports;
it is what a service passes when it turns SCHEMA-VALIDATE's answer into a
condition.  A condition may carry either spelling.

This condition is the native host's own.  It is not CORDIS:VALIDATION-ERROR and
does not descend from it; the host that replaces Cordis should either use this
condition directly or define its own condition and make the schema seam signal
that one.  The migration report spells the intended raising rule.")
  (:report (lambda (condition stream)
             (write-string (validation-error-text condition) stream))))

(define-condition schema-inference-error (error)
  ((source :initarg :source :reader schema-inference-error-source))
  (:documentation
   "SOURCE cannot be read as a schema by SCHEMA-FROM.

This is a programming error in a schema literal, not data failing a schema, so it
does not descend from VALIDATION-ERROR.")
  (:report (lambda (condition stream)
             (format stream "cannot infer schema from ~s"
                     (schema-inference-error-source condition)))))

(defun %property-name (key)
  "KEY as a message spells a property name: a string as-is, a symbol downcased."
  (if (stringp key) key (string-downcase (symbol-name key))))

(defun %path-segment-name (segment)
  "SEGMENT as a dotted path spells it, index or property."
  (if (integerp segment) (princ-to-string segment) (%property-name segment)))

(defun %path-prefix (path)
  "PATH as `$', `$.name', and `$[0]' segments."
  (with-output-to-string (stream)
    (write-string "$" stream)
    (dolist (segment path)
      (if (integerp segment)
          (format stream "[~d]" segment)
          (format stream ".~a" (%property-name segment))))))

(defun validation-error-text (condition)
  "CONDITION's report: its message, its issues, or both, with a path prefix.

A resolver's condition carries MESSAGE and PATH and reads as `$.path message'; an
aggregate channel condition carries ISSUES and reads as the list of them."
  (let ((message (validation-error-message condition))
        (path (validation-error-path condition))
        (issues (validation-error-issues condition)))
    (cond
      (issues
       (format nil "invalid config:~{~%  - ~a~}"
               (mapcar (lambda (issue)
                         (destructuring-bind (text &optional issue-path) issue
                           (if issue-path
                               (format nil "~a (at ~{~a~^.~})" text
                                       (mapcar #'%path-segment-name issue-path))
                               text)))
                       issues)))
      (path (format nil "~a ~a" (%path-prefix path) message))
      (t (or message "invalid value")))))

(defun validation-error (message &optional path)
  "Signal a VALIDATION-ERROR carrying MESSAGE at PATH."
  (error 'validation-error :message message :path (or path '())))

;;; ---------------------------------------------------------------------------
;;; The schema object
;;; ---------------------------------------------------------------------------

(defvar *schema-index* 0
  "Hands out the identity every schema carries for serialization.")

(defclass schema (closer-mop:funcallable-standard-object)
  ((uid :initarg :uid :initform (incf *schema-index*) :accessor schema-uid)
   (type :initarg :type :initform nil :accessor schema-type)
   (meta :initarg :meta :initform '() :accessor schema-meta)
   (skey :initarg :skey :initform nil :accessor schema-sk)
   (inner :initarg :inner :initform nil :accessor schema-inner)
   (list :initarg :list :initform nil :accessor schema-list)
   (dict :initarg :dict :initform nil :accessor schema-dict-entries)
   (callback :initarg :callback :initform nil :accessor schema-callback)
   (constructor :initarg :constructor :initform nil :accessor schema-constructor)
   (builder :initarg :builder :initform nil :accessor schema-builder)
   (value :initarg :value :initform nil :accessor schema-value)
   (preserve :initarg :preserve :initform nil :accessor schema-preserve))
  (:metaclass closer-mop:funcallable-standard-class)
  (:documentation
   "One node of a schema, callable as (FUNCALL SCHEMA DATA &optional OPTIONS).

TYPE names the resolver.  META is a plist of display and default entries, and is
the one slot SETF is expected to reach.  INNER, LIST, DICT, SKEY, CONSTRUCTOR,
BUILDER, and VALUE carry the type's payload; CALLBACK and PRESERVE belong to
TRANSFORM."))

(defun schema-p (value)
  "Whether VALUE is a schema."
  (typep value 'schema))

(defun %install-schema-function (schema)
  "Make SCHEMA callable as (FUNCALL SCHEMA DATA &optional OPTIONS)."
  (closer-mop:set-funcallable-instance-function
   schema (lambda (data &optional options) (schema-resolve data schema options))))

(defun make-schema (&rest initargs)
  "Create a schema from slot-name and value pairs."
  (let ((schema (apply #'make-instance 'schema initargs)))
    (%install-schema-function schema)
    schema))

(defun schema-copy (schema &rest initargs)
  "Return a fresh schema carrying SCHEMA's fields, overridden by INITARGS.

Every meta builder goes through here, so a builder leaves its base alone.  The
copy takes a fresh UID; the slots holding structures are shallow-copied, as the
source's builders do."
  (let ((copy (allocate-instance (find-class 'schema))))
    (dolist (slot (closer-mop:class-slots (find-class 'schema)))
      (let ((name (closer-mop:slot-definition-name slot)))
        (setf (slot-value copy name) (slot-value schema name))))
    (setf (slot-value copy 'uid) (incf *schema-index*))
    (loop for (name value) on initargs by #'cddr
          ;; INITARGS may spell a slot as a keyword; SLOT-VALUE wants the
          ;; package's own symbol.
          do (setf (slot-value copy (if (keywordp name)
                                        (intern (symbol-name name)
                                                (symbol-package 'uid))
                                        name))
                   value))
    (%install-schema-function copy)
    copy))

(defun %plist-set (plist key value)
  "Return a fresh plist with KEY bound to VALUE, preserving entry order."
  (let ((copy (copy-list plist)))
    (let ((tail (member key copy :test #'equal)))
      (if tail
          (setf (second tail) value)
          (setf copy (append copy (list key value)))))
    copy))

(defun %meta-merge (base override)
  "Return a plist with BASE's entries and OVERRIDE's shadowing them."
  (let ((result (copy-list base)))
    (loop for (key value) on override by #'cddr
          do (setf result (%plist-set result key value)))
    result))

(defun %meta-default (meta)
  "Return (VALUES DEFAULT PRESENT-P) for META's :DEFAULT entry."
  (let ((tail (member :default meta :test #'eq)))
    (values (second tail) (not (null tail)))))

;;; ---------------------------------------------------------------------------
;;; Value helpers
;;; ---------------------------------------------------------------------------
;;; The data model is the tree's: a plist is an object, a vector is an array,
;;; NIL is false, and the symbol NULL is JSON null.  The JSON seam's helpers are
;;; reused so the empty-object marker the reader mints is understood too.

(defun %nullable-p (value)
  "Whether VALUE stands for null or an absent value."
  (or (null value) (json-null-p value)))

(defun %plain-object-p (value)
  "Whether VALUE is a plist this model reads as an object."
  (json-object-p value))

(defun %normalize-object (value)
  "VALUE with the explicit empty-object marker folded to NIL."
  (if (eq value +empty-object+) nil value))

(defun %plist-value (plist key)
  "PLIST's KEY, or NIL when it has no such entry."
  (nth-value 0 (json-object-field plist key)))

(defun %entry-present-p (data key)
  "Whether DATA holds KEY, which is what tells a value from an omission."
  (if (vectorp data)
      (and (integerp key) (<= 0 key) (< key (length data)))
      (loop for (name) on data by #'cddr thereis (equal name key))))

(defun %data-ref (container key)
  "Read KEY out of CONTAINER: a vector index or a plist entry."
  (if (and (vectorp container) (integerp key))
      (aref container key)
      (%plist-value container key)))

(defun %deep-equal (left right)
  "Structural equality over the value model, with numeric equality by value."
  (cond ((and (numberp left) (numberp right)) (= left right))
        ((and (vectorp left) (vectorp right))
         (and (= (length left) (length right))
              (loop for index from 0 below (length left)
                    always (%deep-equal (aref left index) (aref right index)))))
        ((and (consp left) (consp right))
         (and (%deep-equal (car left) (car right))
              (%deep-equal (cdr left) (cdr right))))
        (t (equal left right))))

(defun %clone (value)
  "A copy of VALUE deep enough that a default cannot be written through."
  (cond ((consp value) (copy-tree value))
        ((and (vectorp value) (not (stringp value))) (copy-seq value))
        (t value)))

(defun %render (value)
  "VALUE as a single-failure message spells it."
  (format nil "~a" value))

(defun %render-data (value)
  "VALUE as the union and intersect messages spell it."
  (format nil "~s" value))

(defun %js-type (value)
  "The coarse type the intersect branch compares."
  (cond ((null value) :null)
        ((consp value) :object)
        ((vectorp value) (if (stringp value) :string :object))
        ((numberp value) :number)
        ((typep value 'boolean) :boolean)
        ((functionp value) :function)
        ((symbolp value) :symbol)
        (t :object)))

;;; ---------------------------------------------------------------------------
;;; Inference
;;; ---------------------------------------------------------------------------

(defun schema-from (source)
  "Coerce SOURCE into a schema.

An existing schema passes through, NIL means ANY, a scalar becomes a required
constant, a primitive constructor name becomes that kind, and any other symbol,
class, or function becomes an instance check.  Anything else is a programming
error in a schema literal."
  (cond ((null source) (schema-any))
        ((schema-p source) source)
        ((stringp source) (schema-required (schema-const source)))
        ((numberp source) (schema-required (schema-const source)))
        ((typep source 'boolean) (schema-required (schema-const source)))
        ((and (symbolp source)
              (member (symbol-name source) '("STRING" "NUMBER" "BOOLEAN" "FUNCTION")
                      :test #'string-equal))
         (schema-required
          (cond ((string-equal (symbol-name source) "STRING") (schema-string))
                ((string-equal (symbol-name source) "NUMBER") (schema-number))
                ((string-equal (symbol-name source) "BOOLEAN") (schema-boolean))
                (t (schema-function)))))
        ((or (symbolp source) (typep source 'class) (functionp source))
         (schema-required (schema-is source)))
        (t (error 'schema-inference-error :source source))))

;;; ---------------------------------------------------------------------------
;;; Constructors
;;; ---------------------------------------------------------------------------

(defun make-typed-schema (type &rest fields)
  "Build a schema of TYPE from slot-name and value pairs.

The container kinds get the empty default the source gives them, which is what
makes an omitted value resolve to an empty container rather than nothing."
  (let ((schema (apply #'make-schema :type type fields)))
    (when (member type '(:object :dict :array))
      (setf (schema-meta schema)
            (list :default (if (eq type :array) #() '()))))
    schema))

(defun schema-any ()
  "Schema accepting anything."
  (make-typed-schema :any))

(defun schema-const (value)
  "Schema accepting exactly VALUE."
  (make-typed-schema :const :value value))

(defun schema-string ()
  "Schema accepting strings, with optional length bounds."
  (make-typed-schema :string))

(defun schema-number ()
  "Schema accepting numbers, with optional range and step constraints."
  (make-typed-schema :number))

(defun schema-natural ()
  "Schema accepting non-negative integers."
  (schema-min (schema-step (schema-number) 1) 0))

(defun schema-boolean ()
  "Schema accepting booleans."
  (make-typed-schema :boolean))

(defun schema-function ()
  "Schema accepting functions."
  (make-typed-schema :function))

(defun schema-is (constructor)
  "Schema accepting values of CONSTRUCTOR, a type specifier or class."
  (make-typed-schema :is :constructor constructor))

(defun schema-array (inner)
  "Schema accepting a vector whose elements resolve through INNER."
  (make-typed-schema :array :inner (schema-from inner)))

(defun schema-dict (inner &optional skey)
  "Schema accepting a plist whose values resolve through INNER.

SKEY resolves the keys and defaults to a symbol check, because a plist's keys are
symbols.  A caller whose keys are strings passes (SCHEMA-IS 'STRING)."
  (make-typed-schema :dict
                     :inner (schema-from inner)
                     :skey (or skey (schema-is 'symbol))))

(defun schema-object (entries)
  "Schema accepting a plist whose declared keys resolve through ENTRIES.

ENTRIES is a plist of key to schema.  Unknown keys are preserved, as the source
object resolver preserves them; a caller that needs them refused checks the key
set itself, which TOKEN-METER and COMPACTION-BASIC already do."
  (make-typed-schema
   :object
   :dict (loop for (key value) on entries by #'cddr
               append (list key (schema-from value)))))

(defun schema-union (members)
  "Schema accepting a value that any member of MEMBERS accepts."
  (make-typed-schema :union :list (mapcar #'schema-from members)))

(defun schema-intersect (members)
  "Schema accepting a value every member of MEMBERS accepts."
  (make-typed-schema :intersect :list (mapcar #'schema-from members)))

(defun schema-transform (inner callback &optional preserve)
  "Schema resolving through INNER and then handing the result to CALLBACK.

PRESERVE keeps the second callback call from being made; the source's adapted
input has no reader beyond that call, so the second value is answered only for a
caller that asks for it."
  (make-typed-schema :transform :inner (schema-from inner)
                               :callback callback :preserve preserve))

(defun schema-lazy (builder)
  "Schema whose inner schema BUILDER builds on first use."
  (make-typed-schema :lazy :builder builder))

;;; ---------------------------------------------------------------------------
;;; Meta builders
;;; ---------------------------------------------------------------------------

(defun schema-meta-builder (schema key value)
  "Return a copy of SCHEMA whose meta binds KEY to VALUE."
  (let ((copy (schema-copy schema)))
    (setf (schema-meta copy) (%plist-set (schema-meta copy) key value))
    copy))

(defun schema-required (schema &optional (value t))
  "Mark SCHEMA as required, or not when VALUE is NIL."
  (schema-meta-builder schema :required value))

(defun schema-hidden (schema &optional (value t))
  "Mark SCHEMA as hidden from a form."
  (schema-meta-builder schema :hidden value))

(defun schema-loose (schema &optional (value t))
  "Make SCHEMA answer its default rather than signalling on a bad value."
  (schema-meta-builder schema :loose value))

(defun schema-disabled (schema &optional (value t))
  "Mark SCHEMA as disabled."
  (schema-meta-builder schema :disabled value))

(defun schema-collapse (schema &optional (value t))
  "Mark SCHEMA as collapsed in a form."
  (schema-meta-builder schema :collapse value))

(defun schema-default (schema value)
  "Substitute VALUE for an omitted value."
  (schema-meta-builder schema :default value))

(defun schema-comment (schema text)
  "Attach a comment."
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
  "Attach an arbitrary meta entry."
  (schema-meta-builder schema key value))

(defun schema-role (schema role &optional extra)
  "Attach a renderer role and its role-specific metadata."
  (let ((copy (schema-meta-builder schema :role role)))
    (setf (schema-meta copy) (%plist-set (schema-meta copy) :extra extra))
    copy))

(defun schema-deprecated (schema)
  "Add a deprecated badge."
  (let ((copy (schema-copy schema)))
    (setf (schema-meta copy)
          (%plist-set (schema-meta copy) :badges
                      (append (copy-list (getf (schema-meta copy) :badges))
                              (list (list :text "deprecated" :type "danger")))))
    copy))

(defun schema-experimental (schema)
  "Add an experimental badge."
  (let ((copy (schema-copy schema)))
    (setf (schema-meta copy)
          (%plist-set (schema-meta copy) :badges
                      (append (copy-list (getf (schema-meta copy) :badges))
                              (list (list :text "experimental" :type "warning")))))
    copy))

;;; ---------------------------------------------------------------------------
;;; Numeric and pattern checks
;;; ---------------------------------------------------------------------------

(defun %check-within-range (data meta description options &optional skip-min)
  "Signal unless DATA sits between META's bounds.

DESCRIPTION names what is measured, so a string length and a number report the
same way.  SKIP-MIN drops the lower bound, which an array whose element has a
default does, the empty array being legal then."
  (let ((max (getf meta :max))
        (min (getf meta :min)))
    (when (and max (> data max))
      (validation-error (format nil "expected ~a <= ~a but got ~a"
                                description max data)
                        (getf options :path)))
    (when (and min (not skip-min) (< data min))
      (validation-error (format nil "expected ~a >= ~a but got ~a"
                                description min data)
                        (getf options :path)))))

(defun %multiple-of-p (data min step)
  "Whether DATA sits a whole number of STEPs above MIN.

The comparison is on the quotient rather than a remainder, so a step such as 0.1
does not misjudge 0.3 because of binary float representation."
  (let ((step (abs step)))
    (and (plusp step)
         (let ((ratio (/ (- data (or min 0)) step)))
           (or (integerp ratio)
               (<= (abs (- ratio (round ratio))) 1d-9))))))

;;; ---------------------------------------------------------------------------
;;; Resolvers
;;; ---------------------------------------------------------------------------
;;; Each takes (DATA SCHEMA OPTIONS STRICT) and answers (VALUES OUTPUT ADAPTED).

(defun resolve-any (data schema options strict)
  (declare (ignore schema options strict))
  (values data nil))

(defun resolve-const (data schema options strict)
  (declare (ignore strict))
  (let ((value (schema-value schema)))
    (if (%deep-equal data value)
        (values value nil)
        (validation-error (format nil "expected ~a but got ~a"
                                  (%render value) (%render data))
                          (getf options :path)))))

(defun resolve-string (data schema options strict)
  (declare (ignore strict))
  (unless (stringp data)
    (validation-error (format nil "expected string but got ~a" (%render data))
                      (getf options :path)))
  (%check-within-range (length data) (schema-meta schema) "string length" options)
  (values data nil))

(defun resolve-number (data schema options strict)
  (declare (ignore strict))
  (unless (numberp data)
    (validation-error (format nil "expected number but got ~a" (%render data))
                      (getf options :path)))
  (let ((meta (schema-meta schema)))
    (%check-within-range data meta "number" options)
    (when (and (getf meta :step)
               (not (%multiple-of-p data (getf meta :min) (getf meta :step))))
      (validation-error (format nil "expected number multiple of ~a but got ~a"
                                (getf meta :step) data)
                        (getf options :path))))
  (values data nil))

(defun resolve-boolean (data schema options strict)
  (declare (ignore schema strict))
  (if (typep data 'boolean)
      (values data nil)
      (validation-error (format nil "expected boolean but got ~a" (%render data))
                        (getf options :path))))

(defun resolve-function (data schema options strict)
  (declare (ignore schema strict))
  (if (functionp data)
      (values data nil)
      (validation-error (format nil "expected function but got ~a" (%render data))
                        (getf options :path))))

(defun %constructor-name (constructor)
  "CONSTRUCTOR as a message spells it."
  (cond ((stringp constructor) constructor)
        ((typep constructor 'class) (%property-name (class-name constructor)))
        ((symbolp constructor) (%property-name constructor))
        (t (princ-to-string constructor))))

(defun %constructor-match-p (data constructor)
  "Whether DATA is an instance CONSTRUCTOR describes.

CONSTRUCTOR is normally a type specifier, a class, or a symbol naming either.
A class-name string is accepted too: it resolves against the CL package first,
which covers the built-in type names a configuration literal spells, and then
against a class interned in this package."
  (cond ((stringp constructor)
         (or (let ((symbol (find-symbol (string-upcase constructor) :cl)))
               (and symbol
                    (handler-case (typep data symbol)
                      (error () nil))))
             (let ((class (find-class (intern constructor) nil)))
               (and class (typep data class)))))
        (t (handler-case (typep data constructor)
             (error () nil)))))

(defun resolve-is (data schema options strict)
  (declare (ignore strict))
  (let ((constructor (schema-constructor schema)))
    (if (%constructor-match-p data constructor)
        (values data nil)
        (validation-error (format nil "expected ~a but got ~a"
                                  (%constructor-name constructor) (%render data))
                          (getf options :path)))))

(defun resolve-array (data schema options strict)
  (declare (ignore strict))
  (unless (and (vectorp data) (not (stringp data)))
    (validation-error (format nil "expected array but got ~a" (%render data))
                      (getf options :path)))
  (let ((inner (schema-inner schema)))
    (%check-within-range (length data) (schema-meta schema) "array length" options
                         (not (%nullable-p (getf (schema-meta inner) :default))))
    (values (coerce (loop for index from 0 below (length data)
                          collect (schema-property data index inner options))
                    'vector)
            nil)))

(defun resolve-dict (data schema options strict)
  ;; NIL is the empty plist, so an omitted value that took the empty-object
  ;; default arrives here as NIL and is read as one.
  (setf data (%normalize-object data))
  (unless (or (null data) (%plain-object-p data))
    (validation-error (format nil "expected object but got ~a" (%render data))
                      (getf options :path)))
  (let ((inner (schema-inner schema))
        (skey (schema-sk schema))
        (entries '()))
    (loop for (key) on data by #'cddr
          do (let ((resolved-key
                     (handler-case (schema-resolve key skey options)
                       (error (condition)
                         (if strict nil (error condition))))))
               (when resolved-key
                 (setf entries
                       (list* (schema-property data key inner options)
                              resolved-key
                              entries)))))
    (values (nreverse entries) nil)))

(defun resolve-object (data schema options strict)
  (setf data (%normalize-object data))
  (unless (or (null data) (%plain-object-p data))
    (validation-error (format nil "expected object but got ~a" (%render data))
                      (getf options :path)))
  (let ((declared (schema-dict-entries schema))
        (entries '()))
    (loop for (key inner) on declared by #'cddr
          do (let ((value (schema-property data key inner options)))
               ;; An entry the schema declares but the data lacks is dropped
               ;; unless it resolved to something; an omitted property stays
               ;; omitted rather than becoming NIL in the output.
               (when (or (not (%nullable-p value))
                         (%entry-present-p data key))
                 (setf entries (list* value key entries)))))
    (unless strict
      (loop for (key value) on data by #'cddr
            unless (member key declared :test #'equal)
              do (setf entries (list* value key entries))))
    (values (nreverse entries) nil)))

(defun %merge-plists (result data)
  "Return RESULT with the entries of DATA it does not already carry."
  (let ((merged (copy-list result))
        (extra '()))
    (loop for (key value) on data by #'cddr
          unless (or (member key merged :test #'equal)
                     (member key extra :test #'equal))
            do (setf extra (list* value key extra)))
    (nconc merged (nreverse extra))))

(defun resolve-union (data schema options strict)
  "Try each member in turn, reporting the union's type string when all fail."
  (dolist (inner (schema-list schema))
    (handler-case
        (return-from resolve-union (schema-resolve data inner options strict))
      (error () nil)))
  (validation-error (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (%render-data data))
                    (getf options :path)))

(defun resolve-intersect (data schema options strict)
  (let ((members (schema-list schema)))
    (when (null members)
      (return-from resolve-intersect (values data nil)))
    (let ((result nil)
          (assigned nil))
      (dolist (inner members)
        (let ((value (schema-resolve data inner options t)))
          (unless (%nullable-p value)
            (cond ((not assigned)
                   (setf result value assigned t))
                  ((not (eq (%js-type result) (%js-type value)))
                   (validation-error
                    (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (%render-data data))
                    (getf options :path)))
                  ((and (consp result) (consp value))
                   (setf result (%merge-plists result value)))
                  ((not (%deep-equal result value))
                   (validation-error
                    (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (%render-data data))
                    (getf options :path)))))))
      (when (and (not strict) (%plain-object-p data))
        (setf result (%merge-plists result data)))
      (values result nil))))

(defun resolve-transform (data schema options strict)
  (declare (ignore strict))
  (let ((callback (schema-callback schema)))
    (multiple-value-bind (result adapted)
        (schema-resolve data (schema-inner schema) options t)
      (if (schema-preserve schema)
          (values (funcall callback result) nil)
          (values (funcall callback result)
                  (funcall callback (if adapted adapted data)))))))

(defun resolve-lazy (data schema options strict)
  (unless (schema-p (schema-inner schema))
    (let ((inner (schema-from (funcall (schema-builder schema)))))
      (setf (schema-inner schema) inner)
      (setf (schema-meta inner)
            (%meta-merge (schema-meta schema) (schema-meta inner)))))
  (schema-resolve data (schema-inner schema) options strict))

(defun %resolver-for (type)
  "The resolver for TYPE, or NIL when TYPE is not a native kind."
  (case type
    (:any #'resolve-any)
    (:const #'resolve-const)
    (:string #'resolve-string)
    (:number #'resolve-number)
    (:boolean #'resolve-boolean)
    (:function #'resolve-function)
    (:is #'resolve-is)
    (:array #'resolve-array)
    (:dict #'resolve-dict)
    (:object #'resolve-object)
    (:union #'resolve-union)
    (:intersect #'resolve-intersect)
    (:transform #'resolve-transform)
    (:lazy #'resolve-lazy)))

(defun schema-resolve (data schema &optional options strict)
  "Resolve DATA against SCHEMA, returning (VALUES OUTPUT ADAPTED).

An omitted SCHEMA passes DATA through.  A nullish DATA with a declared default
is replaced by that default; a required one signals.  An unknown type is an
error rather than a passthrough.  A loose schema answers its default instead of
signalling."
  (unless schema
    (return-from schema-resolve (values data nil)))
  (let ((ignore (getf options :ignore)))
    (when (and ignore (funcall ignore data schema))
      (return-from schema-resolve (values data nil))))
  (when (and (%nullable-p data)
             (not (eq (schema-type schema) :lazy))
             (not (getf options :present)))
    (when (getf (schema-meta schema) :required)
      (validation-error "missing required value" (getf options :path)))
    (let ((current schema)
          (fallback nil)
          (present nil))
      (multiple-value-setq (fallback present) (%meta-default (schema-meta schema)))
      (loop while (and current
                       (eq (schema-type current) :intersect)
                       (not present))
            do (setf current (first (schema-list current)))
               (if current
                   (multiple-value-setq (fallback present)
                     (%meta-default (schema-meta current)))
                   (setf fallback nil present nil)))
      (unless present
        (return-from schema-resolve (values data nil)))
      (setf data (%clone fallback))))
  (let ((resolver (%resolver-for (schema-type schema))))
    (unless resolver
      (validation-error (format nil "unsupported type ~s" (schema-type schema))
                        (getf options :path)))
    (handler-case (funcall resolver data schema options strict)
      (error (condition)
        (if (getf (schema-meta schema) :loose)
            (values (getf (schema-meta schema) :default) nil)
            (error condition))))))

(defun schema-property (data key schema options)
  "Resolve DATA's entry KEY against SCHEMA, reporting failures at KEY's path.

PRESENCE is carried into the resolution, because an entry the data holds is a
value even when it is NIL (JSON false), while only an absent entry may take the
schema's default."
  (let ((options (%plist-set (%plist-set options :path
                                         (append (getf options :path) (list key)))
                             :present (%entry-present-p data key))))
    (handler-case (schema-resolve (%data-ref data key) schema options)
      (validation-error (condition)
        (if (getf options :autofix)
            (getf (schema-meta schema) :default)
            (error condition))))))

(defun schema-parse (schema value)
  "Resolve VALUE against SCHEMA and answer it, signalling on a refusal.

The throwing counterpart of SCHEMA-VALIDATE.  Note the argument order is the
schema first, as the validate slot's name reads; SCHEMA-RESOLVE keeps the source
order (data first) for the callers that already write it."
  (nth-value 0 (schema-resolve value schema)))

(defun schema-validate (schema value)
  "Validate VALUE against SCHEMA for the configuration seam.

Returns (VALUES OUTPUT NIL) on success, or (VALUES NIL ISSUES) where ISSUES is a
list of (MESSAGE PATH) pairs.  That is the shape a Cordis config validator
expects, so a schema drops into a service's configuration slot unchanged.
Failures that are not validation errors propagate."
  (handler-case (values (schema-resolve value schema '()) nil)
    (validation-error (condition)
      (let ((issues (validation-error-issues condition)))
        (if issues
            (values nil issues)
            (values nil (list (list (validation-error-text condition)
                                    (validation-error-path condition)))))))))

;;; ---------------------------------------------------------------------------
;;; Type strings and serialization
;;; ---------------------------------------------------------------------------

(defun schema-to-string (schema &optional inline)
  "Render SCHEMA as a compact type string."
  (when (null schema)
    (return-from schema-to-string "any"))
  (case (schema-type schema)
    (:any "any")
    (:const (let ((value (schema-value schema)))
              (if (stringp value) (format nil "~s" value) (%render value))))
    (:string "string")
    (:number "number")
    (:boolean "boolean")
    (:function "function")
    (:is (%constructor-name (schema-constructor schema)))
    (:array (format nil "~a[]" (schema-to-string (schema-inner schema) t)))
    (:dict (format nil "{ [key: ~a]: ~a }"
                   (schema-to-string (schema-sk schema))
                   (schema-to-string (schema-inner schema))))
    (:object
     (let ((entries (schema-dict-entries schema)))
       (if (null entries)
           "{}"
           (format nil "{ ~{~a~^, ~} }"
                   (loop for (key inner) on entries by #'cddr
                         collect (format nil "~a~:[?~;~]: ~a"
                                         (%property-name key)
                                         (getf (schema-meta inner) :required)
                                         (schema-to-string inner)))))))
    (:union
     (let ((text (format nil "~{~a~^ | ~}"
                         (mapcar #'schema-to-string (schema-list schema)))))
       (if inline (format nil "(~a)" text) text)))
    (:intersect
     (format nil "~{~a~^ & ~}"
             (mapcar (lambda (inner) (schema-to-string inner t))
                     (schema-list schema))))
    (:transform (schema-to-string (schema-inner schema) inline))
    (:lazy (if (schema-p (schema-inner schema))
               (schema-to-string (schema-inner schema) inline)
               "lazy"))
    (t (format nil "Schema<~a>" (%property-name (schema-type schema))))))

(defvar *schema-json-refs* nil
  "Non-NIL while SCHEMA-TO-JSON walks a graph.")

(defun %schema-field-ref (value)
  "VALUE as a serialized field: a schema becomes its uid, anything else stands."
  (if (schema-p value) (schema-to-json value) value))

(defun %schema-data (schema)
  "SCHEMA's fields as a plist, with nested schemas reduced to their uid."
  (list :uid (schema-uid schema)
        :type (schema-type schema)
        :meta (copy-tree (schema-meta schema))
        :skey (%schema-field-ref (schema-sk schema))
        :inner (%schema-field-ref (schema-inner schema))
        :list (mapcar #'%schema-field-ref (schema-list schema))
        :dict (loop for (key inner) on (schema-dict-entries schema) by #'cddr
                    append (list key (%schema-field-ref inner)))
        :callback (and (schema-callback schema)
                       (princ-to-string (schema-callback schema)))
        :constructor (and (schema-constructor schema)
                          (%constructor-name (schema-constructor schema)))
        :value (schema-value schema)
        :preserve (schema-preserve schema)))

(defun schema-to-json (schema)
  "Serialize SCHEMA into a uid and refs pair.

The result is (:UID N :REFS ((uid . data) ...)), where each refs entry describes
one node.  A shared or recursive schema is written once."
  (if *schema-json-refs*
      (let ((uid (schema-uid schema)))
        (unless (assoc uid *schema-json-refs*)
          (push (cons uid nil) *schema-json-refs*)
          (setf (cdr (assoc uid *schema-json-refs*)) (%schema-data schema)))
        uid)
      (let ((*schema-json-refs* (list (cons (schema-uid schema) nil))))
        (setf (cdr (assoc (schema-uid schema) *schema-json-refs*))
              (%schema-data schema))
        (list :uid (schema-uid schema) :refs (nreverse *schema-json-refs*)))))

(defmethod print-object ((schema schema) stream)
  "Print SCHEMA as its type string."
  (print-unreadable-object (schema stream :type t :identity t)
    (format stream "~a" (schema-to-string schema))))
