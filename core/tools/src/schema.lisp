;;;; schema.lisp --- the author-facing schema DSL, compiled to raw JSON Schema
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/schema.ts, without DEFINE-TOOL).  One
;;;; vocabulary an author writes a tool schema in: scalar nodes with type-correct
;;;; `enum`/`const`, an array node, an object node whose openness must be
;;;; declared, an author-only `json` node for unconstrained JSON, an exact-one
;;;; `oneOf` union, and the four annotations.  Compiling it produces a node of
;;;; the enforced raw subset in DSH.CORE.TOOLS's JSON-SCHEMA unit, so every
;;;; author mistake is refused at compile time rather than enforced at run time.
;;;;
;;;; DEFINE-TOOL is not here.  It is the author-facing entry point of the same
;;;; upstream file, but what it returns is a tool definition — INDEX.TS's type —
;;;; so it lands with that file rather than ahead of it.  The upstream specs
;;;; agree: the type-inference block below is the only part of `schema.spec.ts'
;;;; that reaches DEFINE-TOOL, and none of them does.
;;;;
;;;; Dropped, with the reason.
;;;;
;;;;   The type-level inference layer
;;;;     `InferValue', `InferArgs', `InferProperties', and the sixteen-level
;;;;     depth bound infer a TypeScript type from a schema literal at compile
;;;;     time.  Common Lisp has no such inference over a literal, and nothing at
;;;;     run time reads it, so the whole layer goes — the declarations it feeds
;;;;     are a `deftype' the port cannot state.
;;;;
;;;;   The stack-safe task machine
;;;;     The original compiles through a task stack of five kinds with an
;;;;     explicit destination for each compiled node, so that a five-thousand-deep
;;;;     union cannot exhaust the JavaScript call stack.  The walk here recurses,
;;;;     for the reason JSON-SCHEMA.LISP records, and the compiler's depth bound
;;;;     is the control stack in the same way.
;;;;
;;;;   The destination holders and the define-property install
;;;;     `CompileRoot' exists to install a compiled root into a frame that has not
;;;;     returned yet; returning the node is the same thing here.  The original
;;;;     installs a property through `Object.defineProperty' so that a key named
;;;;     `__proto__' is data rather than an assignment to the prototype; a plist
;;;;     key has no such meaning, so `__proto__' is an ordinary property name
;;;;     here — and the case that pins it, a parameter literally named
;;;;     `__proto__', still holds.

(in-package #:dsh.core.tools)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +author-annotation-keys+ '("description" "title" "default" "examples")
  "The annotation keywords every author node may carry, in copy order.")

(defparameter +invalid-args-code+ "INVALID_ARGS"
  "Canonical code for model-generated arguments that do not satisfy the schema.")

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-condition tool-args-error (harness-error)
  ((violations :initarg :violations :reader tool-args-error-violations))
  (:documentation
   "Invalid model-generated arguments for a typed tool.

The original raises this from the execute path once the arguments have failed
VALIDATE-ARGS, and carries the individual violations so a caller can report them
without parsing the message.  A soft reader — presentation, or the classifier
that decides whether a call may run in parallel — does not raise it: it treats a
nonzero violation count as `no answer' instead."))

(defun make-tool-args-error (violations)
  "Build one TOOL-ARGS-ERROR from VIOLATIONS, one diagnostic per offending path."
  (make-condition 'tool-args-error
                  :code +invalid-args-code+
                  :violations violations
                  :message (format nil "invalid arguments: ~{~a~^; ~}" violations)))

(defun %author-error (control &rest arguments)
  "Signal an author-schema violation through the shared schema error type.

The original's `authorError' throws a JsonSchemaError carrying one message, so a
caller cannot tell an author mistake from a raw-schema one by its type — both are
the same failure to write a usable schema."
  (error (make-json-schema-error (list (apply #'format nil control arguments)))))

;;; ---------------------------------------------------------------------------
;;; Compiling one author node
;;; ---------------------------------------------------------------------------

(defun %assert-author-keys (source path allowed)
  "Reject author-only keys outside one node's declared vocabulary.

The check is what keeps a misspelled or unsupported keyword from being dropped
silently: the original refuses it here rather than compiling it away."
  (dolist (entry (%object-entries source))
    (unless (member (car entry) allowed :test #'string=)
      (%author-error "~a.~a is not supported by the value schema DSL" path (car entry)))))

(defun %author-annotations (input)
  "The annotation entries of INPUT, in the original's copy order, present ones only."
  (loop for key in +author-annotation-keys+
        when (%stated-p input key)
          append (list key (%field input key))))

(defun %compile-value (input path allow-required ancestors)
  "Return the raw schema node the author value schema INPUT compiles to.

INPUT is a plist keyed by the author vocabulary.  ALLOW-REQUIRED admits the
`required' keyword on this node, which only a parameter-map property does: the
node itself does not carry it, requiredness being the map's business.
ANCESTORS names the author objects on the way down, so an author schema that
reaches itself is refused as circular."
  (unless (is-json-schema-record input)
    (%author-error "~a must be a value schema object" path))
  (when (member input ancestors :test #'eq)
    (%author-error "~a is circular" path))
  (let* ((ancestors (cons input ancestors))
         (author-keys (if allow-required
                          (cons "required" +author-annotation-keys+)
                          +author-annotation-keys+))
         (type (%field input "type"))
         (annotations (%author-annotations input)))
    (cond
      ((%stated-p input "oneOf")
       (%assert-author-keys input path (append (list "oneOf" "type") author-keys))
       (when (%stated-p input "type")
         (%author-error "~a cannot declare both type and oneOf" path))
       (let ((one-of (%field input "oneOf")))
         (unless (is-plain-json-array one-of)
           (%author-error "~a.oneOf must be an array of at least two value schemas" path))
         (append (list "oneOf"
                       (coerce (loop for index from 0 below (length one-of)
                                     collect (%compile-value (aref one-of index)
                                                             (format nil "~a.oneOf[~d]" path index)
                                                             nil ancestors))
                               'vector))
                 annotations)))

      ((equal type "json")
       (%assert-author-keys input path (append (list "type") author-keys))
       ;; The annotation-only schema, and the empty object when there is no
       ;; annotation: an empty plist is NIL, which the raw subset reads as null
       ;; rather than as `{}'.
       (or (copy-list annotations) +empty-object+))

      ((equal type "object")
       (%assert-author-keys input path (append (list "type" "properties" "additionalProperties")
                                               author-keys))
       (unless (and (%stated-p input "additionalProperties")
                    (%json-boolean-p (%field input "additionalProperties")))
         (%author-error "~a.additionalProperties must be explicitly true or false" path))
       (append (list "type" "object")
               annotations
               (list "additionalProperties" (%field input "additionalProperties"))
               (when (%stated-p input "properties")
                 ;; The property map's own required markers land on this node, so
                 ;; a declared object carries the requiredness its properties
                 ;; state — the root parameter object is the same rule one level
                 ;; up.
                 (multiple-value-bind (properties required)
                     (%compile-property-map (%field input "properties")
                                            (format nil "~a.properties" path)
                                            ancestors)
                   (append (list "properties" properties)
                           (when required (list "required" required)))))))

      ((equal type "array")
       (%assert-author-keys input path (append (list "type" "items") author-keys))
       (append (list "type" "array")
               annotations
               (when (%stated-p input "items")
                 (list "items" (%compile-value (%field input "items")
                                               (format nil "~a.items" path)
                                               nil ancestors)))))

      ((member type '("string" "number" "integer" "boolean" "null") :test #'equal)
       (%assert-author-keys input path (append (list "type" "enum" "const") author-keys))
       (let ((enum (%field input "enum")))
         (when (%stated-p input "enum")
           (unless (is-plain-json-array enum)
             (%author-error "~a.enum must be a non-empty array of scalar values" path))))
       (append (list "type" type)
               annotations
               (when (%stated-p input "enum")
                 (list "enum" (copy-seq (%field input "enum"))))
               (when (%stated-p input "const")
                 (list "const" (%field input "const")))))

      (t (%author-error "~a.type must be string/number/integer/boolean/null/array/object/json, or use oneOf"
                        path)))))

(defun %compile-property-map (input path ancestors)
  "Return two values: the compiled property map of INPUT, and its required names.

The map is a plist keyed by property name, or +EMPTY-OBJECT+ when INPUT declares
no property — an empty plist is NIL, which the raw subset reads as null rather
than as `{}'.  The second value is a vector of the names marked `required: true',
in declaration order, or NIL when none is."
  (unless (is-json-schema-record input)
    (%author-error "~a must be an object of value schemas" path))
  (when (member input ancestors :test #'eq)
    (%author-error "~a is circular" path))
  (let ((ancestors (cons input ancestors))
        (properties '())
        (required '()))
    (dolist (entry (%object-entries input))
      (let ((key (car entry))
            (property (cdr entry)))
        (unless (is-json-schema-record property)
          (%author-error "~a.~a must be a value schema object" path key))
        (when (and (%stated-p property "required") (not (eq t (%field property "required"))))
          (%author-error "~a.~a.required must be true when present" path key))
        (when (eq t (%field property "required"))
          (push key required))
        (setf properties
              (append properties
                      (list key (%compile-value property (format nil "~a.~a" path key)
                                                t ancestors))))))
    (values (or properties +empty-object+)
            (when required (coerce (nreverse required) 'vector)))))

;;; ---------------------------------------------------------------------------
;;; The two entry points
;;; ---------------------------------------------------------------------------

(defun value-schema-spec-to-json-schema (spec)
  "Compile one author-facing value schema to the enforced raw JSON Schema subset.

The author-only `json' node compiles to an annotation-only schema, which is the
subset's spelling of unconstrained JSON.  Every violation of the author
vocabulary — and of the raw subset the result must satisfy — is a
JSON-SCHEMA-ERROR."
  (assert-supported-json-schema (%compile-value spec "schema" nil '())))

(defun parameter-schema-spec-to-json-schema (spec)
  "Compile an implicit parameter object into raw JSON Schema.

The result is object-rooted and open: openness is what the caller's `required'
annotations leave alone, and a parameter map has no `additionalProperties' of its
own.  A property marked `required: true' becomes an entry in the root's
`required' vector, in declaration order."
  (multiple-value-bind (properties required) (%compile-property-map spec "parameters" '())
    (assert-supported-json-schema
     (append (list "type" "object" "properties" properties)
             (when required (list "required" required))))))

;;; ---------------------------------------------------------------------------
;;; Validating model-generated arguments
;;; ---------------------------------------------------------------------------

(defun validate-args (spec args)
  "Return the violations of ARGS against the parameter schema SPEC, or NIL.

ARGS may be malformed; the answer is path-qualified diagnostics in walk order.
The empty diagnostic path names the implicit argument object, so a violation of
the root reads `\"arguments\"', and a property of it reads `\"path\"' — which is
what the arguments a model sends are labelled with."
  (validate-json-schema-value (parameter-schema-spec-to-json-schema spec) args ""))