;;;; json-schema.lisp --- the enforced JSON Schema subset
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/json-schema.ts).  One subset of JSON
;;;; Schema, shared by tool outputs, generated PTC mode types, subagents, and
;;;; workflows: any JSON root, an annotation-only schema for unconstrained JSON,
;;;; one scalar `type`, object `properties`/`required`/boolean
;;;; `additionalProperties`, array `items`, type-correct scalar `enum`/`const`,
;;;; and exact-one `oneOf`.  A keyword outside this subset is rejected rather
;;;; than accepted without enforcement, and every offending path in a tree is
;;;; reported instead of stopping at the first.
;;;;
;;;; A schema node is a plist keyed by the wire field names — the same model
;;;; EIKONAL.HARNESS.UTIL.JSON reads provider payloads with, which is why the readers here
;;;; are JSON-OBJECT-FIELD rather than GETF.  An array (ONE-OF, ENUM, REQUIRED)
;;;; is a general vector, false is NIL, null is the symbol `NULL', and true is T.
;;;; `{}' is +EMPTY-OBJECT+, and it is a legal schema node: it is the
;;;; annotation-only form that accepts any JSON value.
;;;;
;;;; Dropped, with the reason.
;;;;
;;;;   The realm and prototype probes
;;;;     `hasIntrinsicConstructor', `isIntrinsicObjectPrototype', and the
;;;;     cross-realm plainness tests exist to catch a forged or foreign
;;;;     prototype.  A plist and a vector have no prototype to forge, so the
;;;;     whole group goes.  What is left of the two upstream predicates —
;;;;     `isPlainJsonRecord` and `isJsonSchemaRecord` — is one test, because the
;;;;     second only adds the enumerable-own-string-keys rule: a plist key must
;;;;     be a string here, since a symbol key would be read under its own
;;;;     spelling rather than the wire name it stands for.
;;;;
;;;;   The sparse and decorated array checks
;;;;     A vector has no holes and cannot carry extra own properties, so
;;;;     `isPlainJsonArray` here is the general-vector test alone — the same
;;;;     judgement EIKONAL.HARNESS.UTIL.VALUES and EIKONAL.HARNESS.CORE.SESSION make, and it has to be
;;;;     the same one, or a value that one boundary admits the other refuses.
;;;;
;;;;   The `catches' flag, and which walks recurse
;;;;     The original walks a schema, a property map, and a schema/value pair
;;;;     with hand-rolled stacks, so that a deep union cannot exhaust the call
;;;;     stack; its frames also carry a `catches' flag, because reading a property
;;;;     twice through a getter can throw.  A plist has no getter, so the flag
;;;;     has nothing to catch, and there is no value to read twice: the flag is
;;;;     what goes.  The raw-schema walk keeps its task stack, because a schema
;;;;     nested a hundred thousand deep is past what the control stack holds, and
;;;;     the Python projection's deep-chain cases assert exactly that (see
;;;;     PY-TYPES.LISP).  The path a task carries is a reversed list of segments
;;;;     rather than a finished string, so extending one is a cons and the walk
;;;;     stays linear in time as well as in text.  The schema/value walk still
;;;;     recurses, the way EIKONAL.HARNESS.UTIL.VALUES' traversal does; its deepest case is
;;;;     the five thousand the raw-schema specs use, which the control stack
;;;;     holds.
;;;;
;;;;   What the recursion costs
;;;;     One throw survives: a node whose `type' is present but not one of the
;;;;     seven reaches ASSERT-NEVER, and it leaves the walk rather than becoming
;;;;     a violation — which is what the original does too, its unknown-type
;;;;     frame being the one that does not catch.
;;;;
;;;;   Negative zero is a JSON number here
;;;;     `isJsonNumber' refuses -0, because `JSON.stringify(-0)' is "0" and so
;;;;     has no lossless spelling in JavaScript.  EIKONAL.HARNESS.UTIL.VALUES states the
;;;;     other half of that for this port: a float keeps its sign through
;;;;     printing here, so -0.0 round-trips and is lossless.  A predicate that
;;;;     refused it would refuse a value this port's own JSON layer writes and
;;;;     reads back, so it is admitted, in the schema constant as in the value
;;;;     under it.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +schema-types+ '("object" "array" "string" "number" "integer" "boolean" "null")
  :test #'equalp
  :documentation "The seven single-type keywords the subset accepts, in message order.")

(alexandria:define-constant +constraint-keywords+ '("type" "oneOf" "properties" "required" "additionalProperties" "items" "enum" "const")
  :test #'equalp
  :documentation "Keywords that constrain a value, as opposed to carrying an annotation.")

(alexandria:define-constant +annotation-keywords+ '("description" "title" "default" "examples")
  :test #'equalp
  :documentation "Keywords the subset ignores for validation, after checking what they hold.")

(alexandria:define-constant +one-of-sibling-keywords+ '("properties" "required" "additionalProperties" "items" "enum" "const")
  :test #'equalp
  :documentation "Keywords that are invalid beside ONE-OF, and that require a TYPE on their own.")

(alexandria:define-constant +keyword-placement+ '(("properties" "object")
    ("required" "object")
    ("additionalProperties" "object")
    ("items" "array")
    ("enum" "string" "number" "integer" "boolean" "null")
    ("const" "string" "number" "integer" "boolean" "null"))
  :test #'equalp
  :documentation "Which types each keyword belongs to, in the original's check order.
An entry maps a keyword to the type list it is allowed on.")

(alexandria:define-constant +unsupported-schema-code+ "UNSUPPORTED_SCHEMA"
  :test #'equalp
  :documentation "Canonical code for a schema outside the enforced subset.")

;;; ---------------------------------------------------------------------------
;;; Failure
;;; ---------------------------------------------------------------------------

(define-condition json-schema-error (harness.error)
  ((violations :initarg :violations :reader json-schema-error-violations))
  (:documentation
   "A raw schema outside the enforced subset, or an author-schema violation.

VIOLATIONS holds every offending path in walk order, which is what an author
sees instead of one message at a time; the message joins them.  Build one with
MAKE-JSON-SCHEMA-ERROR, which is where the message is assembled — SBCL's
MAKE-CONDITION does not run INITIALIZE-INSTANCE, so a constructor method could
not do it here (the same finding EIKONAL.HARNESS.LLM.LLM's MAKE-LLM-ERROR records)."))

(defun make-json-schema-error (violations)
  "Build one JSON-SCHEMA-ERROR from VIOLATIONS, one description per offending path.

The code is UNSUPPORTED_SCHEMA and the message is `unsupported JSON schema: '
followed by the violations joined with `; '.  The original reports the same
text and reads VIOLATIONS off the condition, so both are kept."
  (make-condition 'json-schema-error
                  :code +unsupported-schema-code+
                  :violations violations
                  :message (format nil "unsupported JSON schema: ~{~a~^; ~}" violations)))

;;; ---------------------------------------------------------------------------
;;; The shape of a schema and of a value, in this port's model
;;; ---------------------------------------------------------------------------

(defun is-json-schema-record (value)
  "Whether VALUE is a raw schema object here: a plist keyed by strings, or `{}'.

The keys are strings because a raw schema is a wire object: its field names are
JSON's, where a symbol key would be read under its own spelling rather than the
name it stands for.  An empty plist is not one of these — it is NIL, which is
JSON false — so the empty object is +EMPTY-OBJECT+, and it is a legal schema
node: the annotation-only form."
  (or (eq value +empty-object+)
      (and (consp value)
           (loop for (key) on value by #'cddr
                 always (stringp key)))))

(defun is-plain-json-array (value)
  "Whether VALUE is a JSON array here: a general vector.

A string is a vector too, and a bit-vector as well, and each of those has its own
JSON spelling; a vector with a declared element type is how binary data is
spelled.  None of them is an array, so the test is the element type, which is
what EIKONAL.HARNESS.UTIL.VALUES and EIKONAL.HARNESS.CORE.SESSION test for the same question."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %json-number-p (value)
  "Whether VALUE is a number JSON carries without loss.

An integer or a finite float.  A ratio and a complex have no JSON spelling, and
an infinity or a NaN is what a JSON writer would have to spell as null, so all
four are refused.  Negative zero is admitted; see the file header.

This is the judgement EIKONAL.HARNESS.UTIL.VALUES and EIKONAL.HARNESS.UTIL.JSON each make in their own
package, kept in step with them rather than shared, exactly as those two are kept
in step with each other."
  (cond ((integerp value) t)
        ((floatp value) (not (or (sb-ext:float-infinity-p value)
                                 (sb-ext:float-nan-p value))))
        (t nil)))

(defun %json-integer-p (value)
  "Whether VALUE is a JSON integer: a number with no fractional part.

`Number.isInteger' is the original's test, and it admits a number that came from
a JSON literal like `1e5' — a double here, not an integer — so an exact integer
and an integral float are both integers and only a fractional one is not."
  (and (%json-number-p value)
       (or (integerp value)
           (and (floatp value) (= value (fround value))))))

(defun %json-boolean-p (value)
  "Whether VALUE is one of the two JSON booleans: T, or NIL.

The symbol `NULL' is neither.  It is JSON null, a value of its own in this
port's model, and a field whose declared type is `boolean' has no null."
  (or (eq value t) (null value)))

(defun %scalar-matches-p (type value)
  "Whether VALUE is a legal scalar of TYPE, which is one of the five scalar types."
  (cond ((string= type "string") (stringp value))
        ((string= type "number") (%json-number-p value))
        ((string= type "integer") (%json-integer-p value))
        ((string= type "boolean") (%json-boolean-p value))
        ((string= type "null") (json-null-p value))
        (t (assert-never type "JsonSchemaType"))))

(defun %stated-field (object name)
  "Return two values: NAME's value in OBJECT, and whether OBJECT states NAME.

NIL is JSON false here, so an entry that holds false is stated and a value read
cannot tell it from an absent one; this answers both questions the way the
original's `Object.hasOwn' plus an indexed read does."
  (json-object-field object name))

(defun %stated-p (object name)
  "Whether OBJECT states NAME, whether or not its value is NIL."
  (nth-value 1 (json-object-field object name)))

(defun %field (object name)
  "NAME's value in OBJECT, or NIL when absent — read through JSON-OBJECT-FIELD,
so a wire name reaches its entry."
  (json-object-field object name))

(defun %closed-object-p (schema)
  "Whether SCHEMA closes its object by stating `additionalProperties: false'.

JSON false is NIL here, so presence is asked first: an absent
`additionalProperties' follows JSON Schema's open default, and the original's
`additionalProperties !== false' answers the same way for an absent one."
  (and (%stated-p schema "additionalProperties")
       (null (%field schema "additionalProperties"))))

(defun %object-entries (object)
  "OBJECT's entries as a list of (KEY . VALUE), in the order OBJECT states them.

A node that is not an object here — a vector, a string, NIL — has no entries
rather than being an error, because every caller reaches this after a shape test
that admitted the value it is walking."
  (if (eq object +empty-object+)
      '()
      (if (consp object)
          (loop for (key value) on object by #'cddr collect (cons key value))
          '())))

;;; ---------------------------------------------------------------------------
;;; Walking a raw schema
;;; ---------------------------------------------------------------------------
;;; VIOLATIONS is collected in walk order through a log rather than by returning
;;; it, because a node's own violations and its children's interleave in a fixed
;;; order that the tests pin: a child's violations come before its parent's
;;; tail checks, exactly where the original's stack pushes them.

(defstruct (schema-violation-log (:constructor %make-schema-violation-log))
  "Accumulator holding schema violations in the order they were found."
  (reversed '()))

(defun %log-violation (log control &rest arguments)
  "Append the text CONTROL and ARGUMENTS render to LOG."
  (push (apply #'format nil control arguments) (schema-violation-log-reversed log))
  log)

(defun %logged-violations (log)
  "LOG's violations, in walk order."
  (nreverse (schema-violation-log-reversed log)))

(defun %path-string (path)
  "PATH's text: a reversed list of segments whose oldest element is the root name.

Segments are carried reversed so that extending a path is a cons rather than a
copy.  A walk a hundred thousand deep would otherwise build a hundred thousand
strings, each longer than the last, and the walk would be quadratic in text."
  (with-output-to-string (stream)
    (dolist (segment (reverse path))
      (write-string segment stream))))

(defstruct (schema-task-stack (:constructor %make-schema-task-stack))
  "The deferred work of the raw-schema walk.

It is a struct rather than a bare list so a helper can extend it: a list passed
as an argument would be a private binding, and a push there would not reach the
walk's own stack."
  (items '()))

(defun %check-schema-node (root root-path log)
  "Log every violation in the tree rooted at ROOT, whose diagnostic path is ROOT-PATH.

The walk keeps an explicit task stack rather than using the call stack, so a
schema nested hundreds of thousands deep cannot exhaust it — the same reason the
original keeps a hand-rolled stack.  ROOT-PATH is a reversed list of path
segments; see %PATH-STRING."
  (let ((stack (%make-schema-task-stack))
        (seen (make-hash-table :test #'eq)))
    (push (list :enter root root-path) (schema-task-stack-items stack))
    (loop while (schema-task-stack-items stack)
          for task = (pop (schema-task-stack-items stack))
          do (case (first task)
               (:leave (remhash (second task) seen))
               (:one-of-tail
                (destructuring-bind (node path) (rest task)
                  (dolist (key +one-of-sibling-keywords+)
                    (when (%stated-p node key)
                      (%log-violation log "~a.~a is not supported beside oneOf"
                                      (%path-string path) key)))))
               (:object-tail
                (destructuring-bind (node path properties) (rest task)
                  (%check-object-schema-tail node path properties log)))
               (t
                (destructuring-bind (node path) (rest task)
                  (%enter-schema-node node path log stack seen)))))))

(defun %enter-schema-node (node path log stack seen)
  "Check NODE itself, then push its children's tasks onto STACK.

A node's own violations are logged before any child's, and a child's before the
tails that follow it, which is the order the original's stack produces.  SEEN
holds the containers on the way down, so a schema that reaches itself is
reported as circular while one leaf shared by two parents is not."
  (unless (is-json-schema-record node)
    (%log-violation log "~a must be a schema object" (%path-string path))
    (return-from %enter-schema-node nil))
  (when (gethash node seen)
    (%log-violation log "~a is circular" (%path-string path))
    (return-from %enter-schema-node nil))
  (setf (gethash node seen) t)
  (push (list :leave node) (schema-task-stack-items stack))
  ;; Keywords outside the vocabulary, and the annotations' payloads.
  (dolist (key (%object-entries node))
    (let ((name (car key)))
      (cond ((member name +constraint-keywords+ :test #'string=) nil)
            ((member name +annotation-keywords+ :test #'string=)
             (unless (is-json-value (cdr key))
               (%log-violation log "~a.~a annotation must be lossless JSON data"
                               (%path-string path) name)))
            (t (%log-violation log "~a.~a is not a supported keyword (subset: type/oneOf/properties/required/additionalProperties/items/enum/const + annotations)"
                               (%path-string path) name)))))
  (when (and (%stated-p node "description") (not (stringp (%field node "description"))))
    (%log-violation log "~a.description must be a string" (%path-string path)))
  (when (and (%stated-p node "title") (not (stringp (%field node "title"))))
    (%log-violation log "~a.title must be a string" (%path-string path)))

  (let ((has-type (%stated-p node "type"))
        (has-one-of (%stated-p node "oneOf")))
    (cond
      ((and has-type has-one-of)
       (%log-violation log "~a cannot declare both type and oneOf" (%path-string path))
       (return-from %enter-schema-node nil))
      ((not (or has-type has-one-of))
       (dolist (key +one-of-sibling-keywords+)
         (when (%stated-p node key)
           (%log-violation log "~a.~a requires type or oneOf" (%path-string path) key)))
       (return-from %enter-schema-node nil))
      (has-one-of
       ;; The branch count is checked first; the branches themselves are
       ;; walked next, and the sibling check last, which is the order the
       ;; original's task stack runs them in.
       (let ((one-of (%field node "oneOf")))
         (push (list :one-of-tail node path) (schema-task-stack-items stack))
         (if (or (not (is-plain-json-array one-of)) (< (length one-of) 2))
             (%log-violation log "~a.oneOf must be an array of at least two schemas" (%path-string path))
             ;; Pushed from the last branch down, so the first branch is the
             ;; first popped.
             (loop for index from (1- (length one-of)) downto 0
                   do (push (list :enter (aref one-of index)
                                  (cons (format nil ".oneOf[~d]" index) path))
                            (schema-task-stack-items stack))))
         (return-from %enter-schema-node nil)))))

  (let ((type (%field node "type")))
    (cond
      ((is-plain-json-array type)
       (%log-violation log "~a.type must be a single type string (type arrays are not supported)" (%path-string path))
       (return-from %enter-schema-node nil))
      ((or (not (stringp type)) (not (member type +schema-types+ :test #'string=)))
       (%log-violation log "~a.type must be one of ~{~a~^/~}" (%path-string path) +schema-types+)
       (return-from %enter-schema-node nil)))
    (dolist (entry +keyword-placement+)
      (when (and (%stated-p node (car entry))
                 (not (member type (cdr entry) :test #'string=)))
        (%log-violation log "~a.~a is not supported on type \"~a\"" (%path-string path) (car entry) type)))
    (cond
      ((string= type "object")
       (let ((properties (when (%stated-p node "properties") (%field node "properties"))))
         (push (list :object-tail node path properties) (schema-task-stack-items stack))
         (when (%stated-p node "properties")
           (if (is-json-schema-record properties)
               (loop for entry in (reverse (%object-entries properties))
                     do (push (list :enter (cdr entry)
                                    (cons (format nil ".properties.~a" (car entry)) path))
                              (schema-task-stack-items stack)))
               ;; Properties are pushed in reverse so the first is popped first.
               (%log-violation log "~a.properties must be an object of schemas" (%path-string path))))))
      ((string= type "array")
       (when (%stated-p node "items")
         (push (list :enter (%field node "items") (cons ".items" path))
               (schema-task-stack-items stack))))
      (t (%check-scalar-schema node path type log))))
  nil)

(defun %check-object-schema-tail (node path properties log)
  "Log one object node's REQUIRED and ADDITIONAL-PROPERTIES violations, after its
property schemas — the position the original's object-tail task holds.

The properties are walked before this runs, so a bad property schema is reported
before `required' names it — the order a caller reads the two in."
  (when (%stated-p node "required")
    (let ((required (%field node "required")))
      (cond ((or (not (is-plain-json-array required))
                 (not (every #'stringp required)))
             (%log-violation log "~a.required must be an array of strings" (%path-string path)))
            (t (let ((declared (if (is-json-schema-record properties) properties +empty-object+)))
                 (loop for name across required
                       unless (%stated-p declared name)
                         do (%log-violation log "~a.required names ~s which is not in properties"
                                            (%path-string path) name)))))))
  (when (and (%stated-p node "additionalProperties")
             (not (%json-boolean-p (%field node "additionalProperties"))))
    (%log-violation log "~a.additionalProperties must be a boolean" (%path-string path))))

(defun %check-scalar-schema (node path type log)
  "Log the violations of one scalar node NODE of TYPE: its ENUM, then its CONST."
  (let* ((has-enum (%stated-p node "enum"))
         (enum (%field node "enum"))
         (enum-valid (and has-enum
                          (is-plain-json-array enum)
                          (plusp (length enum))
                          (every (lambda (entry) (%scalar-matches-p type entry)) enum))))
    (when (and has-enum (not enum-valid))
      (%log-violation log "~a.enum must be a non-empty array of ~a values" (%path-string path) type))
    (when (%stated-p node "const")
      (let ((const (%field node "const")))
        (cond ((not (%scalar-matches-p type const))
               (%log-violation log "~a.const must be a ~a value" (%path-string path) type))
              ((and enum-valid (null (position const enum :test #'equal)))
               (%log-violation log "~a.const must be one of ~a.enum when both are declared"
                               (%path-string path) (%path-string path))))))))

(defun assert-supported-json-schema (schema)
  "Signal JSON-SCHEMA-ERROR unless SCHEMA belongs to the enforced subset.

An annotation-only schema is the standard unconstrained-JSON form and is
accepted; a caller that needs an object root uses ASSERT-OBJECT-JSON-SCHEMA.  The
original's assertion narrows a TypeScript type and answers nothing; here the
schema is returned, so a caller can thread it the way the original's own specs
do through their `asserted' helper."
  (let ((log (%make-schema-violation-log)))
    (%check-schema-node schema (list "schema") log)
    (let ((violations (%logged-violations log)))
      (when violations (error (make-json-schema-error violations)))))
  schema)

(defun assert-object-json-schema (schema)
  "Signal JSON-SCHEMA-ERROR unless SCHEMA is supported and has an object root.

The object-root rule is what subagent and workflow structured outputs need, and
it is the only addition this assertion makes; a schema with any violation of its
own reports those instead of the root rule, as the original does."
  (let* ((log (%make-schema-violation-log)))
    (%check-schema-node schema (list "schema") log)
    (when (and (null (schema-violation-log-reversed log))
               (or (not (is-json-schema-record schema))
                   (not (%stated-p schema "type"))
                   (not (and (stringp (%field schema "type"))
                             (string= "object" (%field schema "type"))))))
      (%log-violation log "schema.type must be \"object\" (structured output is object-rooted)"))
    (let ((violations (%logged-violations log)))
      (when violations (error (make-json-schema-error violations)))))
  schema)

;;; ---------------------------------------------------------------------------
;;; Validating a value against an asserted schema
;;; ---------------------------------------------------------------------------

(defun %diagnostic-path (path)
  "PATH as a diagnostic names a root: the empty path is the implicit argument object."
  (if (string= path "") "arguments" path))

(defun %property-path (path key)
  "The path of KEY inside PATH, with no leading dot at an implicit root."
  (if (string= path "") key (format nil "~a.~a" path key)))

(defun %lossless-value-violation (path)
  "The generic diagnostic of a value with no lossless JSON spelling."
  (list (format nil "\"~a\" must be a lossless JSON value" (%diagnostic-path path))))

(defun %json-same-p (a b)
  "Whether A and B are the same JSON value.

Two numeric spellings of one number — an integer and an integral float — are the
same value, which is what a JavaScript `===' answers for the single number type
the original has and what `EQUAL' would answer no to here."
  (if (and (numberp a) (numberp b))
      (= a b)
      (equal a b)))

(defun %check-scalar-value (schema value path)
  "Return the violations of VALUE against a scalar node's ENUM and CONST."
  (let ((enum (%field schema "enum")))
    (cond ((and enum (null (position value enum :test #'%json-same-p)))
           (list (format nil "\"~a\" must be one of ~a" (%diagnostic-path path) (json-stringify enum))))
          ((and (%stated-p schema "const")
                (not (%json-same-p value (%field schema "const"))))
           (list (format nil "\"~a\" must be ~a" (%diagnostic-path path) (json-stringify (%field schema "const")))))
          (t '()))))

(defun %check-object-value (schema value path)
  "Return the violations of object VALUE against an object node.

Missing required properties come first, then each declared property that VALUE
states, then the undeclared ones when the node is closed — the original's order,
its tail checks running after its children."
  (if (json-object-p value)
      (let ((properties (or (%field schema "properties") +empty-object+))
            (required (or (%field schema "required") #()))
            (violations '()))
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; violation rather than copied once per violation.
        (loop for name across required
              unless (%stated-p value name)
                do (push (format nil "missing required property \"~a\""
                                 (%property-path path name))
                         violations))
        (dolist (entry (%object-entries properties))
          (let ((key (car entry)))
            (when (%stated-p value key)
              (setf violations (revappend (%check-value (cdr entry) (%field value key)
                                                        (%property-path path key))
                                          violations)))))
        (when (%closed-object-p schema)
          (dolist (entry (%object-entries value))
            (unless (%stated-p properties (car entry))
              (push (format nil "\"~a\" is not a declared property (additionalProperties: false)"
                            (%property-path path (car entry)))
                    violations))))
        (setf violations (nreverse violations))
        (cond (violations violations)
              ((is-json-value value) '())
              (t (list (format nil "\"~a\" must be a lossless JSON object" (%diagnostic-path path))))))
      (list (format nil "\"~a\" must be an object" (%diagnostic-path path)))))

(defun %check-array-value (schema value path)
  "Return the violations of array VALUE against an array node."
  (if (is-plain-json-array value)
      (let ((items (%field schema "items"))
            (violations '()))
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; violation rather than copied once per violation.
        (when items
          (loop for index from 0 below (length value)
                do (setf violations
                         (revappend (%check-value items (aref value index)
                                                  (format nil "~a[~d]" path index))
                                    violations))))
        (setf violations (nreverse violations))
        (cond (violations violations)
              ((is-json-value value) '())
              (t (list (format nil "\"~a\" must be a dense lossless JSON array"
                               (%diagnostic-path path))))))
      (list (format nil "\"~a\" must be an array" (%diagnostic-path path)))))

(defun %check-value (schema value path)
  "Return every violation of VALUE against SCHEMA, whose diagnostic path is PATH.

The schema is trusted to have passed ASSERT-SUPPORTED-JSON-SCHEMA, which is the
original's contract for this walk too; the two shapes a caller may still hand it
unasserted are read the way the original reads them — an absent `type' is the
unconstrained form, and a `type' that is present but not one of the seven reaches
ASSERT-NEVER."
  (let ((one-of (%field schema "oneOf")))
    (when one-of
      (let ((matches 0))
        (loop for branch across one-of
              do (when (null (%check-value branch value path)) (incf matches)))
        (return-from %check-value
          (if (= matches 1)
              '()
              (list (format nil "\"~a\" must match exactly one oneOf branch (matched ~d)"
                            (%diagnostic-path path) matches))))))
    (multiple-value-bind (type stated) (%stated-field schema "type")
      (cond
        ((not stated) (if (is-json-value value) '() (%lossless-value-violation path)))
        ((not (and (stringp type) (member type +schema-types+ :test #'string=)))
         (assert-never type "JsonSchemaType"))
        ((string= type "object") (%check-object-value schema value path))
        ((string= type "array") (%check-array-value schema value path))
        ((string= type "string")
         (if (stringp value) (%check-scalar-value schema value path)
             (list (format nil "\"~a\" must be a string" (%diagnostic-path path)))))
        ((string= type "number")
         (cond ((not (numberp value))
                (list (format nil "\"~a\" must be a number" (%diagnostic-path path))))
               ((not (%json-number-p value))
                (list (format nil "\"~a\" must be a finite JSON number" (%diagnostic-path path))))
               (t (%check-scalar-value schema value path))))
        ((string= type "integer")
         (if (%json-integer-p value)
             (%check-scalar-value schema value path)
             (list (format nil "\"~a\" must be an integer" (%diagnostic-path path)))))
        ((string= type "boolean")
         (if (%json-boolean-p value) (%check-scalar-value schema value path)
             (list (format nil "\"~a\" must be a boolean" (%diagnostic-path path)))))
        ((string= type "null")
         (if (json-null-p value) (%check-scalar-value schema value path)
             (list (format nil "\"~a\" must be null" (%diagnostic-path path)))))
        (t (assert-never type "JsonSchemaType"))))))

(defun validate-json-schema-value (schema value &optional (path "value"))
  "Return the violations of VALUE against SCHEMA, or NIL when VALUE conforms.

Total for arbitrary values: a value of the wrong type is a violation like any
other, so nothing here answers by signalling.  The exception is a schema whose
`type' is not one of the seven, which cannot be reached through
ASSERT-SUPPORTED-JSON-SCHEMA and is a programming error rather than an
unsupported value.  PATH labels the root in diagnostics: the empty string names
the implicit argument object of a tool call."
  (%check-value schema value path))
