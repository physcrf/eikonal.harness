;;;; index.lisp --- the native todo_write tool
;;;;
;;;; P2's first slice: a capability written on the native kernel.  The tool is
;;;; registered through an injected registry and an opaque registration context,
;;;; so this system names no cordis symbol; the composition root decides which
;;;; container owns the registry.
;;;;
;;;; Behavior is the whole-list replacement the existing todo tool states, minus
;;;; the session projection: this slice proves the native path (config object ->
;;;; service -> registered tool -> executed call) before the projection moves.
;;;; The difference is deliberate and recorded here rather than hidden.

(in-package #:eikonal.harness.native.tool-todo)

(defconfig todo-config
  ((max-items :type :positive-integer :default 100
              :documentation "How many items one call may keep.")))

(alexandria:define-constant +todo-write-tool-name+ "todo_write"
  :test #'equalp
  :documentation "The tool's registered name.")

(alexandria:define-constant +todo-statuses+ #("pending" "in_progress" "completed")
  :test #'equalp
  :documentation "The three statuses, kept as the wire strings the model writes.")

(defun %parameters ()
  "The `todo_write' argument contract, in the author value-schema DSL."
  (list "todos"
        (list "type" "array" "required" t
              "description" "The COMPLETE task list, replacing any previous list."
              "items" (list "type" "object"
                            "additionalProperties" nil
                            "properties"
                            (list "content" (list "type" "string" "required" t
                                                  "description" "A short imperative line.")
                                  "status" (list "type" "string" "required" t
                                                 "enum" (copy-seq +todo-statuses+)
                                                 "description" "pending | in_progress | completed."))))))

(defun %output-schema ()
  "The result contract: the canonical list plus its three counts."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "todos" (list "type" "array" "required" t
                            "items" (list "type" "object"
                                          "additionalProperties" nil
                                          "properties"
                                          (list "content" (list "type" "string" "required" t)
                                                "status" (list "type" "string" "required" t))))
              "counts" (list "type" "object" "additionalProperties" nil "required" t
                             "properties"
                             (list "pending" (list "type" "integer" "required" t)
                                   "inProgress" (list "type" "integer" "required" t)
                                   "completed" (list "type" "integer" "required" t))))))

(defun %counts (todos)
  "The three status counts of TODOS, in the output schema's order."
  (let ((pending 0) (in-progress 0) (completed 0))
    (loop for item across todos
          for status = (nth-value 0 (json-object-field item "status"))
          do (cond ((equal status "pending") (incf pending))
                   ((equal status "in_progress") (incf in-progress))
                   ((equal status "completed") (incf completed))))
    (list "pending" pending "inProgress" in-progress "completed" completed)))

(defun %render (arguments value)
  "One-line summary, the same shape the existing todo tool renders."
  (declare (ignore arguments))
  (let ((counts (nth-value 0 (json-object-field value "counts"))))
    (vector (list :type :text
                  :text (format nil "Updated todo list: ~a pending, ~a in progress, ~a completed."
                                (nth-value 0 (json-object-field counts "pending"))
                                (nth-value 0 (json-object-field counts "inProgress"))
                                (nth-value 0 (json-object-field counts "completed")))))))

(define-service todo-tool
    (:documentation
     "The native todo_write tool as a service.

REGISTRY and CONTEXT are injected by the composition root: the registry is where
the tool lands, the context is the layer that owns the registration (an opaque
object to this system).  DEACTIVATE calls the disposer REGISTER answered.")
  ((registry :initarg :registry :reader todo-tool-registry)
   (registration-context :initarg :context :reader todo-tool-registration-context)
   (configuration :initarg :configuration :reader todo-tool-configuration)
   (todos :initform #() :accessor todo-tool-todos)
   (disposer :initform nil :accessor todo-tool-disposer)))

(defun %execute (service arguments)
  "Replace SERVICE's list with ARGUMENTS' `todos', refusing more than the maximum."
  (let ((todos (nth-value 0 (json-object-field arguments "todos")))
        (limit (todo-config-max-items (todo-tool-configuration service))))
    (unless (vectorp todos)
      (error "todos must be an array"))
    (when (> (length todos) limit)
      (error "the todo list has ~d items; this deployment allows at most ~d"
             (length todos) limit))
    (setf (todo-tool-todos service) todos)
    (list "todos" todos "counts" (%counts todos))))

(defmethod activate ((service todo-tool))
  (let ((definition
          (define-tool
            (list :name +todo-write-tool-name+
                  :description "Replace the whole task list and answer its status counts."
                  :parameters (%parameters)
                  :output (list :schema (%output-schema) :render #'%render)
                  :execute (lambda (arguments exec)
                             (declare (ignore exec))
                             (%execute service arguments))))))
    (setf (todo-tool-disposer service)
          (tool-runtime-register (todo-tool-registry service)
                                 (todo-tool-registration-context service)
                                 definition))
    service))

(defmethod deactivate ((service todo-tool))
  (let ((disposer (todo-tool-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (todo-tool-disposer service) nil))
    (values)))

(defmethod print-object ((service todo-tool) stream)
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d todos" (length (todo-tool-todos service)))))
