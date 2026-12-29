;;;; index.lisp --- the native todo_write tool
;;;;
;;;; P2's first slice: a capability written on the native kernel.  The tool is
;;;; registered through an injected registry and an opaque registration context,
;;;; so this system uses no container symbol; the composition root decides which
;;;; context owns the registry.
;;;;
;;;; Behavior is the whole-list replacement the existing todo tool states, minus
;;;; the session projection: this slice proves the native path (config object ->
;;;; service -> registered tool -> executed call) before the projection moves.
;;;; The difference is deliberate and recorded here rather than hidden.

(in-package #:eikonal.harness.native.tool-todo)

(defconfig todo-config
  ((max-items :type :positive-integer :default 100
              :documentation "How many items one call may keep.")
   (allow-parallel-in-progress :type :boolean :default nil
                               :documentation
                               "Whether several items may be in_progress at once.")))

(alexandria:define-constant +todo-write-tool-name+ "todo_write"
  :test #'equalp
  :documentation "The tool's registered name.")

(alexandria:define-constant +todo-statuses+ #("pending" "in_progress" "completed")
  :test #'equalp
  :documentation "The three statuses, kept as the wire strings the model writes.")

(defparameter +description-head+
  (concatenate 'string
               "Record and update a structured task list for the current work. Send the ENTIRE "
               "list every call — it REPLACES the previous list (there are no partial updates, "
               "no per-item edits). Use it to plan multi-step work and show progress: add one "
               "todo per concrete step before you start. "))

(defparameter +description-parallel+
  (concatenate 'string
               "Mark every todo being actively worked "
               "on `in_progress` — several at once when work genuinely runs in parallel (e.g. "
               "concurrent subagents or background commands), one for sequential work; while "
               "work remains, at least one task should be `in_progress`. "))

(defparameter +description-single+
  (concatenate 'string
               "Keep AT MOST ONE todo `in_progress` at a "
               "time; while work remains, exactly one active task should be `in_progress`. "))

(defparameter +description-tail+
  (concatenate 'string
               "Mark a todo "
               "`completed` the moment it is done (do not batch completions), and allow no "
               "`in_progress` item only once all work is complete. Skip the list for trivial "
               "single-step tasks. Statuses: `pending` (not started), `in_progress` (being "
               "worked on now), `completed` (finished)."))

(defun %description (allow-parallel)
  "The model-facing description; only the active-status clause varies."
  (concatenate 'string +description-head+
               (if allow-parallel +description-parallel+ +description-single+)
               +description-tail+))

(defun %canonicalize-todos (raw allow-parallel)
  "The checked, trimmed, string-keyed item vector.

The parameter schema already enforced the status enum and the item shape, so this
adds only the constraints it cannot express: content is trimmed and must be
non-empty and unique, and at most one item may be `in_progress' unless the
deployment allows parallel work."
  (let ((todos '())
        (seen '())
        (active 0))
    (loop for item across raw
          for content = (string-trim '(#\Space #\Tab #\Newline #\Return)
                                     (or (nth-value 0 (json-object-field item "content")) ""))
          do (when (zerop (length content))
               (error "invalid todo: `content` must be a non-empty string"))
             (when (member content seen :test #'equal)
               (error "invalid todos: duplicate content ~a" content))
             (push content seen)
             (let ((status (nth-value 0 (json-object-field item "status"))))
               (when (equal status "in_progress")
                 (incf active))
               (push (list "content" content "status" status) todos)))
    (when (and (not allow-parallel) (> active 1))
      (error "invalid todos: at most one task may be in_progress (got ~d)" active))
    (coerce (nreverse todos) 'vector)))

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

(defun %record-snapshot (exec todos)
  "Append the whole-list snapshot to the calling agent's session.

The ported tool refuses an agentless caller: a list with no session to own it
would vanish on the next call, and the projection would never see it."
  (let ((agent (execution-agent exec)))
    (unless agent
      (error "todo_write requires an owning agent session"))
    (session-append (agent-session agent) :todo/write
                    (list :todos (coerce todos 'vector)))
    todos))

(defun todos-state-schema (value)
  "The projection's state shape: null or the item array."
  (unless (or (null value)
              (and (vectorp value) (not (stringp value))))
    (error "invalid todos projection state: ~s" value))
  value)

(defun todos-fold (state event)
  "The `todos' fold: last `todo/write' wins, `turn/start' clears.

Every other event answers the SAME state reference, which is what tells the
registry no downstream work is needed."
  (case (event-type event)
    (:todo/write (todo-write-event-todos event))
    (:turn/start nil)
    (t state)))

(defun todos-projection-definition ()
  "Build the `todos' projection unit this system contributes.

The state version is 2, as the ported unit's is: it invalidates a persisted cache
written by an older fold.  Boot registers this; the tool service does not, so the
capability stays free of registry wiring it does not own."
  (make-projection-definition
   :key "todos"
   :state-schema #'todos-state-schema
   :init (lambda (header inherited-event-count)
           (declare (ignore header inherited-event-count))
           nil)
   :apply #'todos-fold
   :wire-view-schema #'todos-state-schema
   :wire-view #'identity
   :state-version 2))

(define-service todo-tool
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.session-projection:+session-projections-service-name+)
     :documentation
     "The native todo_write tool as a service.

REGISTRY and CONTEXT are injected by the composition root: the registry is where
the tool lands, the context is the layer that owns the registration (an opaque
object to this system).  DEACTIVATE calls the disposer REGISTER answered.")
  ((registry :initarg :registry :reader todo-tool-registry)
   (registration-context :initarg :context :reader todo-tool-registration-context)
   (projections :initarg :projections :initform nil :reader todo-tool-projections)
   (configuration :initarg :configuration :reader todo-tool-configuration)
   (projection-handle :initform nil :accessor todo-tool-projection-handle)
   (recorder :initarg :recorder :initform #'%record-snapshot
             :reader todo-tool-recorder)
   (todos :initform #() :accessor todo-tool-todos)
   (disposer :initform nil :accessor todo-tool-disposer)))

(defun %execute (service arguments exec)
  "Replace SERVICE's list with ARGUMENTS' `todos', refusing more than the maximum."
  (let ((todos (nth-value 0 (json-object-field arguments "todos")))
        (limit (todo-config-max-items (todo-tool-configuration service))))
    (unless (vectorp todos)
      (error "todos must be an array"))
    (when (> (length todos) limit)
      (error "the todo list has ~d items; this deployment allows at most ~d"
             (length todos) limit))
    (setf todos (%canonicalize-todos
                 todos (todo-config-allow-parallel-in-progress
                        (todo-tool-configuration service))))
    (setf (todo-tool-todos service) todos)
    (funcall (todo-tool-recorder service) exec todos)
    (list "todos" todos "counts" (%counts todos))))

(defmethod activate ((service todo-tool))
  (let ((definition
          (define-tool
            (list :name +todo-write-tool-name+ :safety :session
                  :description (%description
                                (todo-config-allow-parallel-in-progress
                                 (todo-tool-configuration service)))
                  :parameters (%parameters)
                  :output (list :schema (%output-schema) :render #'%render)
                  :present-call (lambda (arguments)
                                  (list :card :generic
                                        :title "Update todo list"
                                        :kind :other
                                        :raw-input (nth-value 0
                                                              (json-object-field
                                                               arguments "todos"))))
                  :execute (lambda (arguments exec)
                             (%execute service arguments exec))))))
    (setf (todo-tool-projection-handle service)
          (when (todo-tool-projections service)
            (eikonal.harness.native.session-projection:session-projection-registry-register
             (todo-tool-projections service)
             (todo-tool-registration-context service)
             (todos-projection-definition))))
    (setf (todo-tool-disposer service)
          (tool-runtime-register (todo-tool-registry service)
                                 (todo-tool-registration-context service)
                                 definition))
    service))

(defmethod deactivate ((service todo-tool))
  (let ((disposer (todo-tool-disposer service))
        (handle (todo-tool-projection-handle service)))
    (when disposer
      (funcall disposer)
      (setf (todo-tool-disposer service) nil))
    (when handle
      (eikonal.harness.native.session-projection:projection-handle-dispose handle)
      (setf (todo-tool-projection-handle service) nil))
    (values)))

(defmethod print-object ((service todo-tool) stream)
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d todos" (length (todo-tool-todos service)))))
