;;;; index.lisp --- the D2 probe: one tool with no framework below it
;;;;
;;;; The deepening roadmap asks for a native version of one ~500-line tool before
;;;; deciding whether the cordis/schemastery layer is worth replacing wholesale.
;;;; This file is that probe: `todo_write' as a CLOS class, a context struct, and a
;;;; macro that turns the author parameter spec into both the JSON Schema the model
;;;; sees and a predicate compiled at macroexpansion time.  It uses no DEFSERVICE,
;;;; no DEFPLUGIN-CLASS, and no SCHEMASTERY.  Nothing here is registered into a
;;;; composition; `docs/native-probe.md' records the measurements.

(in-package #:eikonal.harness.experimental.native-probe)

;;; ---------------------------------------------------------------------------
;;; The tool context and the one author-visible error
;;; ---------------------------------------------------------------------------

(defstruct native-tool-context
  "What a probe tool needs from its deployment: one append function.

APPEND receives an event type keyword and a payload plist.  The real tool reaches
a Cordis context and an Agent session; the probe keeps that seam to one function so
the measurement is about the tool, not the container."
  (append nil :read-only t))

(define-condition native-tool-arguments-error (error)
  ((tool-name :initarg :tool-name :reader native-tool-arguments-error-tool-name))
  (:report (lambda (condition stream)
             (format stream "~a arguments do not match the tool schema"
                     (native-tool-arguments-error-tool-name condition)))))

(defgeneric execute-native-tool (tool context arguments)
  (:documentation "Run TOOL on decoded ARGUMENTS with CONTEXT."))

;;; ---------------------------------------------------------------------------
;;; The compile-time schema and predicate builder
;;; ---------------------------------------------------------------------------
;;; A spec is a symbol (STRING, INTEGER, BOOLEAN), `(ENUM "a" "b")', `(ARRAY
;;; SPEC)', or `(OBJECT (NAME SPEC . OPTIONS) ...)'.  OPTIONS are :REQUIRED and
;;; :DESCRIPTION.  Each compiler answers two values: the JSON Schema form and a
;;; predicate form over a fresh variable.  Both are built while DEFINE-NATIVE-TOOL
;;; expands, so the runtime does no schema walking.

(eval-when (:compile-toplevel :load-toplevel :execute)

(defun %parameter-annotations (options)
  "The schema annotations of OPTIONS, and whether the member is required."
  (destructuring-bind (&key (description nil description-p)
                            (required nil required-p)
                            &allow-other-keys) options
    (values (when description-p (list "description" description))
            (and required-p (not (null required))))))

(defun %compile-spec (spec)
  "Compile SPEC into (VALUES SCHEMA-FORM PREDICATE-FORM)."
  (cond
    ((eq spec 'string)
     (values '(list "type" "string") '(stringp value)))
    ((eq spec 'integer)
     (values '(list "type" "integer") '(integerp value)))
    ((eq spec 'boolean)
     (values '(list "type" "boolean") '(or (eq value t) (null value))))
    ((and (consp spec) (eq (first spec) 'enum))
     (let ((values (rest spec)))
       (values `(list "type" "string" "enum" ,(coerce values 'vector))
               `(member value ',values :test #'equal))))
    ((and (consp spec) (eq (first spec) 'array))
     (multiple-value-bind (item-schema item-predicate) (%compile-spec (second spec))
       (let ((item (gensym "ITEM")))
         (values `(list "type" "array" "items" ,item-schema)
                 `(and (vectorp value)
                       (every (lambda (,item)
                                (let ((value ,item)) ,item-predicate))
                              value))))))
    ((and (consp spec) (eq (first spec) 'object))
     (%compile-object (rest spec)))
    (t (error "native-probe: unsupported parameter spec ~s" spec))))

(defun %compile-object (fields)
  "Compile FIELDS, a list of (NAME SPEC . OPTIONS), into an object schema/predicate."
  (let ((properties '())
        (predicates '())
        (required '()))
    (dolist (field fields)
      (destructuring-bind (name spec &rest options) field
        (multiple-value-bind (field-schema field-predicate) (%compile-spec spec)
          (multiple-value-bind (annotations stated-required)
              (%parameter-annotations options)
            (setf field-schema (append field-schema annotations))
            (push (string-downcase (symbol-name name)) properties)
            (push field-schema properties) ; the two pushes are reversed below
            (push `(multiple-value-bind (value present)
                       (json-object-field value ,(string-downcase (symbol-name name)))
                     (if present
                         (let ((value value)) ,field-predicate)
                         (not ,stated-required)))
                  predicates)
            (when stated-required
              (push (string-downcase (symbol-name name)) required))))))
    (setf properties (loop for (name schema) on (nreverse properties) by #'cddr
                           append (list name schema)))
    (values `(list "type" "object"
                   "properties" (list ,@properties)
                   ,@(when required
                       (list "required" `(vector ,@(nreverse required)))))
            `(and (json-object-p value) ,@(nreverse predicates)))))

) ; eval-when

;;; The macro.
(defmacro define-native-tool (name options parameters &body body)
  "Define NAME as a CLOS tool with a compiled schema, decoder, and execute method.

OPTIONS is `(:NAME \"wire_name\" :DESCRIPTION \"...\")'.  PARAMETERS is the author
spec the builder above consumes.  BODY sees TOOL, CONTEXT, ARGS, and one
`NATIVE-<NAME>-ARGUMENTS-<PARAM>' reader per parameter."
  (declare (ignore options))
  (let* ((package (symbol-package name))
         (tool-name (string-downcase (symbol-name name)))
         (tool-class (intern (format nil "NATIVE-~a" (symbol-name name)) package))
         (args-class (intern (format nil "NATIVE-~a-ARGUMENTS" (symbol-name name))
                             package))
         (schema-fn (intern (format nil "NATIVE-~a-SCHEMA" (symbol-name name))
                            package))
         (validate-fn (intern (format nil "NATIVE-~a-VALIDATE" (symbol-name name))
                              package))
         (decode-fn (intern (format nil "NATIVE-~a-DECODE" (symbol-name name))
                            package))
         (slots '()))
    (multiple-value-bind (schema predicate)
        (%compile-spec (list* 'object parameters))
      (dolist (parameter parameters)
        (let ((slot (intern (symbol-name (first parameter)) package)))
          (push (list slot
                      (intern (format nil "~a-~a" (symbol-name args-class)
                                      (symbol-name slot))
                              package))
                slots)))
      `(progn
         (defclass ,tool-class () ())
         (defclass ,args-class ()
           ,(loop for (slot reader) in (nreverse slots)
                  collect (list slot :initarg (intern (symbol-name slot) :keyword)
                                :reader reader)))
         (defun ,schema-fn ()
           ,schema)
         (defun ,validate-fn (wire)
           (let ((value wire))
             ,predicate))
         (defun ,decode-fn (wire)
           (unless (,validate-fn wire)
             (error 'native-tool-arguments-error :tool-name ,tool-name))
           (make-instance ',args-class
                          ,@(loop for (slot reader) in slots
                                  append (list (intern (symbol-name slot) :keyword)
                                               `(json-object-field
                                                 wire
                                                 ,(string-downcase
                                                   (symbol-name slot)))))))
         (defmethod execute-native-tool ((tool ,tool-class)
                                         (context native-tool-context)
                                         (args ,args-class))
           (declare (ignorable tool context args))
           ,@body)
         ',tool-class))))

;;; ---------------------------------------------------------------------------
;;; The probe tool
;;; ---------------------------------------------------------------------------

(defparameter +todo-statuses+ '("pending" "in_progress" "completed")
  "The closed status vocabulary, as the wire spells it.")

(defun %status-count (todos status)
  (count status todos
         :key (lambda (item) (json-object-field item "status"))
         :test #'equal))

(define-native-tool todo-write
    (:name "todo_write"
     :description "Replace the complete task list for the current session.")
  ((todos (array (object
                  (content string :required t
                           :description "What the task is.")
                  (status (enum "pending" "in_progress" "completed")
                          :required t
                          :description "pending | in_progress | completed")))))
  (let* ((todos (native-todo-write-arguments-todos args))
         (counts (list "pending" (%status-count todos "pending")
                       "inProgress" (%status-count todos "in_progress")
                       "completed" (%status-count todos "completed"))))
    (when (native-tool-context-append context)
      (funcall (native-tool-context-append context) :todo/write
               (list :todos todos)))
    (list "todos" todos "counts" counts)))
