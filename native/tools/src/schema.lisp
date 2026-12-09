;;;; schema.lisp --- the author-facing schema DSL, compiled to raw JSON Schema
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/schema.ts).  One vocabulary an author
;;;; writes a tool schema in: scalar nodes with type-correct `enum`/`const`, an
;;;; array node, an object node whose openness must be declared, an author-only
;;;; `json` node for unconstrained JSON, an exact-one `oneOf` union, and the four
;;;; annotations.  Compiling it produces a node of the enforced raw subset in
;;;; EIKONAL.HARNESS.NATIVE.TOOLS's JSON-SCHEMA unit, so every author mistake is refused at
;;;; compile time rather than enforced at run time.
;;;;
;;;; DEFINE-TOOL is the author-facing entry point of the same upstream file.  It
;;;; was held back until the runtime layer landed, because what it answers is a
;;;; tool definition — INDEX.TS's shape — and it now sits at the bottom of this
;;;; file, against the shape that file's registry reads.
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

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +author-annotation-keys+ '("description" "title" "default" "examples")
  :test #'equalp
  :documentation "The annotation keywords every author node may carry, in copy order.")

(alexandria:define-constant +invalid-args-code+ "INVALID_ARGS"
  :test #'equalp
  :documentation "Canonical code for model-generated arguments that do not satisfy the schema.")

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-condition tool-args-error (harness.error)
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
       (%assert-author-keys input path (list* "oneOf" "type" author-keys))
       (when (%stated-p input "type")
         (%author-error "~a cannot declare both type and oneOf" path))
       (let ((one-of (%field input "oneOf")))
         (unless (is-plain-json-array one-of)
           (%author-error "~a.oneOf must be an array of at least two value schemas" path))
         (list* "oneOf"
                (coerce (loop for index from 0 below (length one-of)
                              collect (%compile-value (aref one-of index)
                                                      (format nil "~a.oneOf[~d]" path index)
                                                      nil ancestors))
                        'vector)
                annotations)))

      ((equal type "json")
       (%assert-author-keys input path (list* "type" author-keys))
       ;; The annotation-only schema, and the empty object when there is no
       ;; annotation: an empty plist is NIL, which is JSON false rather than
       ;; `{}', so the empty object is the keyword.
       (or (copy-list annotations) +empty-object+))

      ((equal type "object")
       (%assert-author-keys input path (list* "type" "properties" "additionalProperties"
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
                   (list* "properties" properties
                          (when required (list "required" required)))))))

      ((equal type "array")
       (%assert-author-keys input path (list* "type" "items" author-keys))
       (append (list "type" "array")
               annotations
               (when (%stated-p input "items")
                 (list "items" (%compile-value (%field input "items")
                                               (format nil "~a.items" path)
                                               nil ancestors)))))

      ((member type '("string" "number" "integer" "boolean" "null") :test #'equal)
       (%assert-author-keys input path (list* "type" "enum" "const" author-keys))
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
no property — an empty plist is NIL, which is JSON false rather than `{}'.  The
second value is a vector of the names marked `required: true',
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
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; property rather than copied once per property.
        (setf properties
              (revappend (list key (%compile-value property (format nil "~a.~a" path key)
                                                   t ancestors))
                         properties))))
    (values (or (nreverse properties) +empty-object+)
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
     (list* "type" "object" "properties" properties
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

;;; ---------------------------------------------------------------------------
;;; Defining a tool
;;; ---------------------------------------------------------------------------
;;; A tool definition is a plist keyed by the wire field names — the same shape
;;; RENDER-TOOLS-SDK and RENDER-TOOLS-SDK-PY already read with %FIELD, so a
;;; definition passes straight to either projection — plus the runtime-only
;;; members the registry reads by their own string keys.
;;;
;;; The original's type parameters (`const S', `const O') infer the argument and
;;; value types from the schema literal.  Common Lisp has no inference over a
;;; literal, so the two projections take the compiled schema and hand the
;;; callbacks the raw plist: a tool validates what it needs in its own body,
;;; which is what the original's declared types were documentation for.

(defun make-tool-definition (options)
  "Build one registry-ready tool definition from OPTIONS.

The author-facing entry point is now the DEFINE-TOOL macro in TOOL.LISP: its legacy
branch asks this function for a definition, and its typed branch asks
TOOL-DEFINITION-PLIST, which composes this same builder.

OPTIONS is a plist of:

  :name        the tool name, which must be unique at registration
  :description the human-readable description sent to the model
  :parameters  the per-property parameter spec, compiled here to an implicit
               open object root
  :output      a plist (:schema SPEC :render FUNCTION [:presentation-meta FN]);
               SPEC is compiled here, RENDER is a pure projection of validated
               arguments and canonical value to model-facing content, and
               PRESENTATION-META is the pure replayable projection computed only
               for top-level calls
  [:defer-loading T]           requests deferred loading of the definition's
                               schema; see EIKONAL.HARNESS.LLM.LLM's deferLoading contract
  [:timeout-ms N]              a positive budget declared for wire parity; the
                               runtime validates it but does not interrupt a
                               running body, and no current tool reads it
  :execute     the body, called with arguments and the run context
  [:project-content FN]        the execution-prepared content transform, called once
                               for a normalized outcome entering post-execute, before
                               `tools/post-execute' policies; a policy replacement
                               remains authoritative
  [:finalize-content FN]       the last-mile content transform, called for every
                               normalized outcome — including the invalid-input
                               failure — with the execution and the result
  [:present-call FN]           the pending-state presenter, called with arguments
  [:present-result FN]         the completed-state presenter, called with
                               arguments and the final result
  [:is-concurrency-safe FN]    the sibling-overlap classifier, called with
                               arguments
  [:retryable T|FN|NIL]       whether a body failure may be retried.  T means
                               any failure; FN is called with the original
                               condition and answers whether this one is; NIL
                               is the same as omitting the option.

The execute path validates the arguments and signals TOOL-ARGS-ERROR on any
violation, so a body never sees model input that does not satisfy the tool's own
schema.  The three soft readers — the two presenters and the classifier — never
signal: they see a nonzero violation count as `no answer' instead (NIL, or a
false classifier), because presentation runs on REPLAY of logged arguments that
may predate the current schema.

Answers the definition.  A definition carries live functions, so it is not a JSON
value and is never handed to a JSON writer as one."
  (let ((name (getf options :name))
        (output (getf options :output))
        (safety (getf options :safety))
        (timeout-ms (getf options :timeout-ms)))
    (when (and safety
               (not (member safety '(:read :session :write :execute :network))))
      (error "tool ~s: :SAFETY must be :read, :session, :write, :execute or :network; got ~s"
             name safety))
    (when (and timeout-ms
               (or (not (%json-number-p timeout-ms)) (not (plusp timeout-ms))))
      (error 'define-tool-timeout-error :name name))
    (let ((defer-loading (getf options :defer-loading)))
      (when (and (member :defer-loading options) (not (eq defer-loading t)))
        (error 'define-tool-defer-loading-error :name name :value defer-loading)))
    (let* ((parameters (parameter-schema-spec-to-json-schema (getf options :parameters)))
           (output-schema (value-schema-spec-to-json-schema (getf output :schema)))
           (validate (lambda (args) (validate-json-schema-value parameters args "")))
           (execute (getf options :execute))
           (project-content (getf options :project-content))
           (finalize-content (getf options :finalize-content))
           (present-call (getf options :present-call))
           (present-result (getf options :present-result))
           (is-concurrency-safe (getf options :is-concurrency-safe))
           (retryable (getf options :retryable))
           (presentation-meta (getf output :presentation-meta)))
      (when (and (member :retryable options)
                 (not (or (null retryable) (eq retryable t) (functionp retryable))))
        (error 'define-tool-retryable-error :name name :value retryable))
      (append
       (list "name" name
             "description" (getf options :description)
             "parameters" parameters
             "output" (list* "schema" output-schema
                             "render" (getf output :render)
                             (when presentation-meta
                               (list "presentation-meta" presentation-meta)))
             "execute" (lambda (args exec)
                         (let ((violations (funcall validate args)))
                           (when violations
                             (error (make-tool-args-error violations))))
                         (funcall execute args exec)))
       (when safety (list "safety" safety))
       (when timeout-ms (list "timeout-ms" timeout-ms))
       (when (member :retryable options)
         (list "retryable" retryable))
       (when (member :defer-loading options)
         (list "defer-loading" (getf options :defer-loading)))
       (when project-content (list "project-content" project-content))
       (when finalize-content (list "finalize-content" finalize-content))
       (when present-call
         (list "present-call"
               (lambda (args)
                 (unless (funcall validate args) (funcall present-call args)))))
       (when present-result
         (list "present-result"
               (lambda (args result)
                 (unless (funcall validate args)
                   (funcall present-result args result)))))
       (when is-concurrency-safe
         (list "is-concurrency-safe"
               (lambda (args)
                 (and (null (funcall validate args))
                      (eq t (funcall is-concurrency-safe args))))))))))
