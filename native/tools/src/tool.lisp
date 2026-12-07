;;;; tool.lisp --- typed tools and typed arguments
;;;;
;;;; The registry's authoring entry point used to be a function that built a
;;;; definition plist from an options plist at activation time: a tool's schema,
;;;; its argument reads, and its body were three hand-kept copies of one shape.
;;;; DEFINE-TOOL is now a top-level macro that emits a tool class, an argument
;;;; class, an EXECUTE-TOOL method, a decoder, a macroexpansion-time argument
;;;; predicate, and a constructor; the plugin's apply creates an instance and asks
;;;; TOOL-DEFINITION-PLIST for the same wire definition the registry reads.
;;;;
;;;; Two representations, frozen (2026-12-01)
;;;;   A TOOL instance is the authoring object: name, description, parameters,
;;;;   output and body live in slots and are read through TOOL-NAME and friends.
;;;;   The registry still stores the wire definition plist -- the same shape the
;;;;   SDK projections and the model-facing schema consume -- and reads it
;;;;   through %DEFINITION-NAME.  That is the boundary, not a half-finished
;;;;   migration: stage B (registry onto TOOL objects) is not planned, because
;;;;   the plist already is the contract every consumer outside this package
;;;;   reads.  The two readers stay separately named so a call site cannot
;;;;   confuse the object with its wire projection.
;;;;
;;;; The raw shape `(define-tool (list ...))' still expands to
;;;; MAKE-TOOL-DEFINITION for a caller that already holds a definition plist
;;;; (tests and raw registrations).  No production tool uses it; all production
;;;; tools are typed.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The two classes
;;; ---------------------------------------------------------------------------

(defclass tool-argument ()
  ((raw :initarg :raw :initform nil :reader tool-argument-raw))
  (:documentation
   "Base class of one tool's decoded arguments.

RAW is the wire plist the instance was decoded from, for a body that needs a
field the static parameter spec could not name — a deployment-computed parameter
map.  It is an escape hatch, not the normal access path: a declared parameter is
read through its generated reader.

A generated subclass carries one slot per declared parameter plus a
`<NAME>-PRESENT-P' slot per parameter, because NIL is a legal JSON value and an
omitted member must stay distinguishable from a stated false.  The class exists so
a method can dispatch on a tool's own arguments instead of on a shape every tool
reads by hand."))

(defclass tool ()
  ((name :initarg :name :reader tool-name)
   (safety :initarg :safety :initform :unknown :reader tool-safety)
   (description :initarg :description :reader tool-description)
   (parameters :initarg :parameters :reader %typed-tool-parameters)
   (output :initarg :output :reader %typed-tool-output)
   (args-class :initarg :args-class :reader %typed-tool-args-class)
   (args-decoder :initarg :args-decoder :reader %typed-tool-args-decoder)
   ;; A macroexpansion-time predicate over the wire arguments.  NIL means the
   ;; constructor's runtime parameter map differs from the compiled one, so the
   ;; generated predicate would not describe it; the execute wrapper then falls
   ;; back to VALIDATE-ARGS for the exact diagnostics.
   (args-validator :initarg :args-validator :initform nil
                   :reader %typed-tool-args-validator)
   (timeout-ms :initarg :timeout-ms :initform nil :reader %typed-tool-timeout-ms)
   (retryable :initarg :retryable :initform nil :reader %typed-tool-retryable)
   (defer-loading :initarg :defer-loading :initform nil :reader %typed-tool-defer-loading)
   (project-content :initarg :project-content :initform nil :reader %typed-tool-project-content)
   (finalize-content :initarg :finalize-content :initform nil :reader %typed-tool-finalize-content)
   (present-call :initarg :present-call :initform nil :reader %typed-tool-present-call)
   (present-result :initarg :present-result :initform nil :reader %typed-tool-present-result)
   (is-concurrency-safe :initarg :is-concurrency-safe :initform nil
                        :reader %typed-tool-is-concurrency-safe)
   (definition-options :initform nil :accessor %typed-tool-definition-options
                       :documentation "The MAKE-TOOL-DEFINITION options this tool was built from.")
   (definition :initform nil :accessor %typed-tool-definition))
  (:documentation
   "One live tool: the static contract plus the context a subclass adds.

The static members (name, description, compiled parameter spec, output contract)
are the same values MAKE-TOOL-DEFINITION receives.  The slots a generated subclass
declares hold what only the activation knows -- the service, the configured cap,
the session -- so the body can read them instead of closing over them at
definition-build time.  DEFINITION caches the wire plist TOOL-DEFINITION-PLIST
answers, so a call to it is idempotent."))

(defmethod print-object ((tool tool) stream)
  "Print TOOL as its model-facing name, not as a closure bag."
  (print-unreadable-object (tool stream :type t :identity t)
    (format stream "~a" (tool-name tool))))

(defmethod describe-object ((tool tool) stream)
  "Describe TOOL's contract and its declared context slots for the REPL."
  (format stream "~&~a~%  name: ~a~%  description: ~a~%  parameters: ~a~%"
          tool
          (tool-name tool)
          (tool-description tool)
          (%typed-tool-parameters tool))
  (format stream "  execute: ~a~%  timeout-ms: ~a~%  retryable: ~a~%"
          (if (%typed-tool-definition tool) "definition built" "lazy")
          (%typed-tool-timeout-ms tool)
          (%typed-tool-retryable tool)))

(defun tool-p (value)
  "Whether VALUE is a TOOL."
  (typep value 'tool))

;;; ---------------------------------------------------------------------------
;;; The execution protocol
;;; ---------------------------------------------------------------------------

(defgeneric execute-tool (tool arguments execution)
  (:documentation
   "Run TOOL on typed ARGUMENTS in EXECUTION.

EXECUTION is the registry's EXECUTION object: the body reads its signal, agent,
and call identity through the accessors.  A DEFINE-TOOL form generates the only
method: the body it was written with, with TOOL bound to the instance, ARGUMENTS
to the decoded instance, and EXECUTION to the object the scheduler minted.  A
direct caller may hand this generic a plist; the generated method decodes it
once through EXECUTION-FROM-PLIST so the body still sees the object."))

;;; ---------------------------------------------------------------------------
;;; The definition codec
;;; ---------------------------------------------------------------------------

(defun tool-definition-plist (definition)
  "Answer DEFINITION as the registry-ready wire plist.

A plist passes through unchanged, so a caller may hand this function either shape.
A TOOL answers the exact definition its generated constructor assembled in
DEFINITION-OPTIONS -- the static contract plus an EXECUTE closure that decodes the
wire arguments and dispatches to EXECUTE-TOOL.  The answer is cached on the
instance, because a definition carries live closures and two builds would make two
different objects."
  (if (not (tool-p definition))
      definition
      (or (%typed-tool-definition definition)
          (setf (%typed-tool-definition definition)
                (make-tool-definition (%typed-tool-definition-options definition))))))

;;; ---------------------------------------------------------------------------
;;; Compiling the parameter spec
;;; ---------------------------------------------------------------------------
;;; The spec is the list DEFINE-TOOL's second argument states:
;;;
;;;   ((url string :required t :description "...")
;;;    (offset number :wire "offset" :description "...")
;;;    (mode (enum "fast" "full") :default "full"))
;;;
;;; A type is one of STRING, NUMBER, INTEGER, BOOLEAN, JSON, `(ARRAY TYPE)', or
;;; `(ENUM "..." ...)'.  The compiled shape is the author value-schema DSL, so
;;; PARAMETER-SCHEMA-SPEC-TO-JSON-SCHEMA still owns the one conversion to raw
;;; JSON Schema and the enforced subset keeps refusing what it always refused
;;; (there is no numeric bound in that subset, so a bound is a body concern).

(defun %parameter-annotations (options)
  "The author annotations of one parameter, in the canonical key order."
  (destructuring-bind (&key (description nil description-p)
                            (title nil title-p)
                            (default nil default-p)
                            &allow-other-keys)
      options
    (append (when description-p (list "description" description))
            (when title-p (list "title" title))
            (when default-p (list "default" default)))))

(defun %parameter-type-name (type)
  "The author schema type string for a scalar TYPE, or NIL."
  (when (symbolp type)
    (let ((name (string-downcase (symbol-name type))))
      (when (member name '("string" "number" "integer" "boolean" "json")
                    :test #'string=)
        name))))

(defun %parameter-item-schema (type path)
  "Compile TYPE as an array item schema, which is the scalar vocabulary."
  (let ((name (%parameter-type-name type)))
    (unless name
      (%author-error "~a.items must be a scalar type, got ~s" path type))
    (if (string= name "json")
        (list "type" "json")
        (list "type" name))))

(defun %parameter-property (type options path)
  "Compile one parameter's TYPE and OPTIONS into the author schema property."
  (let* ((annotations (%parameter-annotations options))
         (required-p (and (member :required options) t))
         (required (when required-p (list "required" t))))
    (cond
      ((%parameter-type-name type)
       (append (list "type" (%parameter-type-name type))
               required
               annotations))

      ((and (consp type) (string= (string-downcase (symbol-name (car type))) "array"))
       (unless (and (= 2 (length type)) (symbolp (second type)))
         (%author-error "~a must be (array TYPE)" path))
       (append (list "type" "array")
               required
               (list "items" (%parameter-item-schema (second type) path))
               annotations))

      ((and (consp type) (string= (string-downcase (symbol-name (car type))) "enum"))
       (unless (cdr type)
         (%author-error "~a must be (enum VALUE ...)" path))
       (append (list "type" "string")
               required
               (list "enum" (coerce (cdr type) 'vector))
               annotations))

      (t (%author-error "~a has an unsupported type ~s" path type)))))

(defun %compile-parameter-specs (specs)
  "Compile SPECS into the author parameter map PARAMETER-SCHEMA-SPEC-TO-JSON-SCHEMA reads.

A tool with no parameters is the empty object, not NIL: an empty plist is JSON
false, and the compiler would refuse it as a parameter map."
  (if (null specs)
      +empty-object+
      (loop for spec in specs
        do (unless (and (consp spec) (symbolp (first spec)) (>= (length spec) 2))
             (%author-error "a parameter spec must be (NAME TYPE ...), got ~s" spec))
        append (destructuring-bind (slot type &rest options &key (wire nil wire-p)
                                                              &allow-other-keys)
                   spec
                 (declare (ignore type))
                   (list (if wire-p wire (string-downcase (symbol-name slot)))
                         (%parameter-property (second spec) options
                                              (string-downcase (symbol-name slot))))))))

;;; ---------------------------------------------------------------------------
;;; The decoder
;;; ---------------------------------------------------------------------------

(defun %typed-argument-decoder-pair (spec)
  "The SLOT and PRESENT initarg pair one parameter spec decodes to."
  (destructuring-bind (slot type &key
                                 (wire nil wire-p)
                                 (required nil)
                                 (default nil default-p)
                                 &allow-other-keys)
      spec
    (declare (ignore type))
    (let* ((wire-name (if wire-p wire (string-downcase (symbol-name slot))))
           (slot-keyword (intern (string-upcase (symbol-name slot)) "KEYWORD"))
           (presence-keyword (intern (format nil "~A-PRESENT-P" (symbol-name slot))
                                     "KEYWORD"))
           (value-form
             (cond
               (default-p
                `(if (%stated-p plist ,wire-name)
                     (%field plist ,wire-name)
                     ,default))
               (required
                `(if (%stated-p plist ,wire-name)
                     (%field plist ,wire-name)
                     (error (make-tool-args-error
                             (list (format nil "~a is required" ,wire-name))))))
               (t `(%field plist ,wire-name)))))
      (list slot-keyword value-form presence-keyword
            `(%stated-p plist ,wire-name)))))

(defun %typed-argument-decoder-form (args-class parameters)
  "The form of ARGS-CLASS's decoder, one SLOT/PRESENT pair per parameter."
  `(make-instance ',args-class
                  :raw plist
                  ,@(loop for spec in parameters
                          append (%typed-argument-decoder-pair spec))))

;;; ---------------------------------------------------------------------------
;;; The compiled argument predicate
;;; ---------------------------------------------------------------------------
;;; The D2 probe showed the value of generating the schema and the predicate from
;;; one author spec at macroexpansion time.  DEFINE-TOOL already generates the
;;; schema; this adds the predicate.  It is a FAST ACCEPT only: a false answer
;;; falls back to VALIDATE-ARGS, which produces the same path-qualified
;;; diagnostics as before.  The predicate is attached only when the constructor's
;;; runtime parameter map is EQUAL to the compiled map; a runtime override (bash's
;;; escalation fields, a configured description) disables it, so the fast path can
;;; never claim a schema it does not describe.

(defun %parameter-type-predicate (type)
  "A predicate form over VALUE for the scalar TYPE, or NIL for fallback.

NIL means \"cannot prove this is valid\", which makes the caller run
VALIDATE-ARGS rather than accept the value.  JSON is deliberately NIL: its
lossiness rules live in the schema validator and are not duplicated here."
  (let ((name (%parameter-type-name type)))
    (cond
      ((and name (string= name "string")) '(stringp value))
      ((and name (string= name "number")) '(%json-number-p value))
      ((and name (string= name "integer")) '(%json-integer-p value))
      ((and name (string= name "boolean")) '(or (eq value t) (null value)))
      ((and name (string= name "json")) nil)
      ((and (consp type) (string= (string-downcase (symbol-name (car type))) "array"))
       (let ((item (and (= 2 (length type)) (%parameter-type-predicate (second type)))))
         (when item
           `(and (is-plain-json-array value)
                 (every (lambda (item)
                          (let ((value item)) ,item))
                        value)))))
      ((and (consp type) (string= (string-downcase (symbol-name (car type))) "enum"))
       (let ((values (cdr type)))
         `(and (stringp value)
               (member value ',values :test #'equal))))
      (t nil))))

(defun %typed-argument-validator-form (parameters)
  "The form of a predicate over the wire argument plist.

One check per parameter: absent optional members pass, absent required members
fail, and present members get the compiled type check.  A parameter whose type
cannot be compiled returns NIL, which makes the whole predicate false and the
execute wrapper fall back to VALIDATE-ARGS."
  `(and (json-object-p plist)
        ,@(loop for spec in parameters
                  collect
                  (destructuring-bind (slot type &key
                                          (wire nil wire-p)
                                          (required nil)
                                          &allow-other-keys)
                      spec
                    (let ((wire-name (if wire-p wire
                                         (string-downcase (symbol-name slot))))
                          (type-form (%parameter-type-predicate type)))
                      `(let ((present (%stated-p plist ,wire-name)))
                         (if (not present)
                             ,(not required)
                             (let ((value (%field plist ,wire-name)))
                               ,(or type-form nil)))))))))

;;; ---------------------------------------------------------------------------
;;; DEFINE-TOOL
;;; ---------------------------------------------------------------------------

(defun %effective-tool-options (initargs default-name default-description
                                default-parameters)
  "Split INITARGS into the effective name, description, parameters, and the rest.

A caller may state `:NAME', `:DESCRIPTION', or `:PARAMETERS' at construction time
to replace the static values the DEFINE-TOOL form carries -- bash's escalation
fields and its description depend on the mounted configuration, and the subagent
tool's wire name and parameter map depend on the provider and preset the
activation resolved.  The first occurrence wins, as it does for MAKE-INSTANCE, and
every override key is removed from the remaining initargs so the instance is not
built with it twice."
  (let ((name-tail (member :name initargs))
        (description-tail (member :description initargs))
        (parameters-tail (member :parameters initargs))
        (descriptions-tail (member :parameter-descriptions initargs)))
    (values (if name-tail (second name-tail) default-name)
            (if description-tail (second description-tail) default-description)
            (if parameters-tail (second parameters-tail) default-parameters)
            (if descriptions-tail (second descriptions-tail) nil)
            (loop for (key value) on initargs by #'cddr
                  unless (member key '(:name :description :parameters
                                       :parameter-descriptions :args-validator))
                    append (list key value)))))

(defun %apply-parameter-descriptions (parameters descriptions)
  "PARAMETERS with each wire name's description replaced from DESCRIPTIONS.

A deployment can state a parameter's prose only at construction time -- the bash
escalation fields and the read limit's configured number are the two cases -- so
this is the one place a compiled parameter map is touched after compilation.  The
property plist is rebuilt rather than mutated, because the compiled map is a
constant."
  (if (null descriptions)
      parameters
      (loop for (name property) on parameters by #'cddr
            append (list name
                         (let ((description (second (member name descriptions
                                                            :test #'equal))))
                           (if description
                               (%parameter-with-description property description)
                               property))))))

(defun %parameter-with-description (property description)
  "PROPERTY with its `description' entry replaced or appended."
  (if (member "description" property :test #'equal)
      (loop for (key value) on property by #'cddr
            append (if (equal key "description")
                       (list key description)
                       (list key value)))
      (append property (list "description" description))))

(defun %option-value (options key)
  "OPTIONS's value for KEY, or NIL when it is absent."
  (second (member key options)))

(defmacro define-tool (first &rest rest)
  "Define one tool, in the typed shape or the legacy plist shape.

Legacy, still accepted while the slices migrate: the argument is a form that
evaluates to a definition plist, e.g. `(list :NAME ...)'.  That shape expands to
MAKE-TOOL-DEFINITION and behaves exactly as the old function did.

Typed:

  (define-tool web-fetch
      (:name \"web_fetch\"
       :description \"...\"
       :slots ((runtime) (max-output-chars)))
    ((url string :required t :description \"...\"))
    BODY...)

emits a `WEB-FETCH-ARGS' class (one slot and one presence slot per parameter), a
`WEB-FETCH-TOOL' class (TOOL plus the declared context slots), the EXECUTE-TOOL
method BODY, a decoder, a macroexpansion-time argument predicate, and
`MAKE-WEB-FETCH-TOOL'.  The constructor takes the
per-activation members as initargs -- `:output' is always required; `:timeout-ms',
`:retryable', `:project-content', `:finalize-content', `:present-call',
`:present-result', and `:is-concurrency-safe' are optional -- plus one initarg per
declared context slot.  The static contract is `:name', `:description', and the
parameter spec.

A parameter is `(NAME TYPE . OPTIONS)': TYPE is STRING, NUMBER, INTEGER, BOOLEAN,
JSON, `(ARRAY TYPE)', or `(ENUM VALUE ...)'; OPTIONS are `:required', `:default',
`:description', `:title', and `:wire' (the wire name, by default NAME downcased)."
  (if (consp first)
      ;; The legacy shape evaluates its plist, so the expansion is the old call.
      `(make-tool-definition ,first)
      (destructuring-bind (options parameters &body body) rest
        ;; The generated symbols belong to the package the tool is defined in,
        ;; which is the compiling file's package -- not the package of the name
        ;; symbol: a tool named READ or WRITE names a COMMON-LISP symbol, and
        ;; interning READ-ARGS there would violate the package lock.
        (let* ((package *package*)
               (tool-class (intern (format nil "~A-TOOL" (symbol-name first)) package))
               (args-class (intern (format nil "~A-ARGS" (symbol-name first)) package))
               (decoder (intern (format nil "DECODE-~A-ARGS" (symbol-name first)) package))
               (validator (intern (format nil "%~A-ARGS-VALID-P" (symbol-name first))
                                  package))
               (constructor (intern (format nil "MAKE-~A-TOOL" (symbol-name first))
                                    package))
               (name (or (%option-value options :name)
                         (string-downcase (symbol-name first))))
               (description (%option-value options :description))
               (safety (%option-value options :safety))
               (slots (%option-value options :slots))
               ;; Compile here, at macroexpansion, so an unsupported parameter
               ;; type is an author error in the defining file rather than a
               ;; plugin-activation failure.
               (compiled-parameters (%compile-parameter-specs parameters)))
          `(progn
             (defclass ,args-class (tool-argument)
               ,(loop for spec in parameters
                      for slot = (first spec)
                      append
                      (list (list slot
                                  :initarg (intern (string-upcase (symbol-name slot))
                                                   "KEYWORD")
                                  :reader (intern (format nil "~A-~A"
                                                          (symbol-name args-class)
                                                          (symbol-name slot))
                                                  package))
                            (list (intern (format nil "~A-PRESENT-P"
                                                  (symbol-name slot))
                                          package)
                                  :initarg (intern (format nil "~A-PRESENT-P"
                                                           (symbol-name slot))
                                                   "KEYWORD")
                                  :reader (intern (format nil "~A-~A-PRESENT-P"
                                                          (symbol-name args-class)
                                                          (symbol-name slot))
                                                  package)))))
             (defclass ,tool-class (tool)
               ,(loop for slot-spec in slots
                      for slot = (if (consp slot-spec) (first slot-spec) slot-spec)
                      collect (list slot
                                    :initarg (intern (string-upcase (symbol-name slot))
                                                     "KEYWORD")
                                    :reader (intern (format nil "~A-~A"
                                                            (symbol-name tool-class)
                                                            (symbol-name slot))
                                                    package))))
             ;; The body's ARGS / TOOL / EXEC are symbols interned in the client
             ;; package, so the lambda list must bind those same symbols rather
             ;; than this macro's own (a different package's symbol of the same
             ;; name is a different variable).
             (defmethod execute-tool ((,(intern "TOOL" package) ,tool-class)
                                      (,(intern "ARGS" package) ,args-class)
                                      ,(intern "EXEC" package))
               ,@body)
             (defun ,decoder (plist)
               ,(%typed-argument-decoder-form args-class parameters))
             (defun ,validator (plist)
               ,(%typed-argument-validator-form parameters))
             (defun ,constructor (&rest initargs)
               (multiple-value-bind (name description parameters descriptions initargs)
                   (%effective-tool-options initargs ,name ,description
                                            ',compiled-parameters)
                 (setf parameters (%apply-parameter-descriptions
                                   parameters descriptions))
                 (let ((tool (apply #'make-instance ',tool-class
                                    (list* :name name
                                           :description description
                                           :safety ,safety
                                           :args-class ',args-class
                                           :args-decoder #',decoder
                                           :args-validator
                                           (and (equal parameters ',compiled-parameters)
                                                #',validator)
                                           :parameters parameters
                                           initargs))))
                   (setf (%typed-tool-definition-options tool)
                         (list* :name name
                                :description description
                                :safety ,safety
                                :parameters (%typed-tool-parameters tool)
                                :execute (lambda (arguments execution)
                                           ;; The parameter specs are the same
                                           ;; author map the legacy definition
                                           ;; validates against, so a typed tool
                                           ;; rejects a wrong-typed argument here
                                           ;; instead of handing it to its body.
                                           ;; Without this, `(read :file-path 42)'
                                           ;; reached the body and failed later
                                           ;; with whatever the body's first use
                                           ;; of the value happened to signal.
                                           (let ((validator
                                                   (%typed-tool-args-validator tool)))
                                             (unless (and validator
                                                          (funcall validator arguments))
                                               (let ((violations
                                                       (validate-args
                                                        (%typed-tool-parameters tool)
                                                        arguments)))
                                                 (when violations
                                                   (error (make-tool-args-error
                                                           violations))))))
                                           (execute-tool tool
                                                         (funcall (%typed-tool-args-decoder tool)
                                                                  arguments)
                                                         (execution-from-plist execution)))
                                initargs))
                   tool))))))))
