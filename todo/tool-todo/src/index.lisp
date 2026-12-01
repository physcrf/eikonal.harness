;;;; index.lisp --- the model-facing whole-list todo tool and the `todos' projection
;;;;
;;;; Port of `packages/todo/tool-todo/src/index.ts'.  The `todo_write' tool is a
;;;; model-facing whole-list replacement: each call appends a `todo/write' snapshot
;;;; to the calling agent's session, replay is last-write-wins, and UIs render from
;;;; the session events.  A non-agent caller has no owning list and is rejected.
;;;; The `todos' session projection folds those snapshots into the current list,
;;;; cleared by the next `turn/start'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name', `export const inject', the schemastery `Config', and
;;;;     `apply(ctx, config)' are one Cordis plugin here.  CORDIS:DEFPLUGIN
;;;;     registers the metadata on the function's name symbol, so the name a
;;;;     configuration row writes is that symbol's hyphenated form and the inject
;;;;     list is read at load time.  The two service names are imported symbols, so
;;;;     they are the exact keys the providing packages register under.
;;;;   `client.ts' and `types.ts' are NOT ported
;;;;     `client.ts' is a pure re-export of `types.ts', and `types.ts' carries only
;;;;     TypeScript interfaces plus the two declaration-merge tables (`SessionEvent
;;;;     Map' and `SessionProjectionMap') that a Common Lisp port has no runtime
;;;;     counterpart for.  Neither file states a runtime constant, so there is
;;;;     nothing to translate; the one runtime vocabulary they describe — the
;;;;     `todos' projection key, the three statuses, and `stateVersion: 2' — is
;;;;     declared in INDEX.TS upstream and is ported below.
;;;;   `invariant.ts' is NOT ported
;;;;     It installs a durable-snapshot invariant through `dsh-invariants', which
;;;;     this repository does not carry.  See the sibling packages' headers for the
;;;;     same omission.
;;;;   `zod' is not used; the schemas are the port's two vocabularies
;;;;     The tool parameters and output are the plist author DSL EIKONAL.HARNESS.CORE.TOOLS
;;;;     compiles (`type'/'required'/'items'/'enum' as strings), not a `zod' object.
;;;;     The plugin configuration is a SCHEMASTERY object, the counterpart of
;;;;     `@deepseek-ai/schemastery', whose one required boolean becomes
;;;;     SCHEMA-REQUIRED around SCHEMA-BOOLEAN.
;;;;   The projection is a DEFSTRUCT unit, not a `register' callback object
;;;;     `ctx.sessionProjections.register({key, stateSchema, init, apply, wire,
;;;;     stateVersion})' becomes MAKE-PROJECTION-DEFINITION plus
;;;;     SESSION-PROJECTION-REGISTRY-REGISTER, the shape every ported projection
;;;;     uses.  The wire view is IDENTITY, so the fold's state is the served value;
;;;;     both schemas are the one union of the null sentinel and the item array.
;;;;   Execution is synchronous
;;;;     `Promise.resolve(value)' is the value itself, and `exec.agent' is read
;;;;     from the port's execution plist as `(execution-agent exec)'.
;;;;   The statuses stay upstream's strings, because the projection serves them
;;;;     Most ported folds spell an enum with keywords.  Here the wire view is the
;;;;     fold's own state and the state carries the item objects unchanged, so the
;;;;     two status strings are kept verbatim: a keyword `:in-progress' would
;;;;     serialize to `in-progress' and change the durable payload upstream writes
;;;;     as `in_progress'.  Object keys are the wire's string keys for the same
;;;;     reason; the one internal event-data key, `:todos', is the port's usual
;;;;     keyword for a session event's payload.
;;;;   Refusals are named conditions
;;;;     The three `toTodoList' failures and the missing-agent failure are classes
;;;;     in ERRORS.LISP, extending the harness base, rather than bare `Error's.

(in-package #:eikonal.harness.todo.tool-todo)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-todo-name+ "tool-todo"
  :test #'equalp
  :documentation "The plugin's registered name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +tool-todo-inject+
  (list +tool-runtime-service-name+
        +session-projections-service-name+)
  "The services the plugin requires, in the original's order: the tool registry it
registers into and the projection registry it contributes the `todos' unit to.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.")

(alexandria:define-constant +todo-write-tool-name+ "todo_write"
  :test #'equalp
  :documentation "The model-facing tool this plugin registers.")

(defparameter +todo-statuses+
  (vector "pending" "in_progress" "completed")
  "Every valid `TodoItem' status, in the original's declaration order.

A vector because it is an `enum' list on the wire and is copied into two schema
positions; the same three strings are the accepted input, the declared output, and
the values the fold serves.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.")

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :allow-parallel-in-progress
         (schemastery:schema-required (schemastery:schema-boolean))))
  "The deployment's explicit todo policy: whether several todos may be
`in_progress' at once.

Required upstream too, because it changes both the model-facing description and
which calls are accepted.  The schema states the shape; a value outside it is
refused at plugin load by the framework's config validator.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The model-facing description
;;; ---------------------------------------------------------------------------

(defparameter +description-head+
  (concatenate 'string
               "Record and update a structured task list for the current work. Send the ENTIRE "
               "list every call — it REPLACES the previous list (there are no partial updates, "
               "no per-item edits). Use it to plan multi-step work and show progress: add one "
               "todo per concrete step before you start. ")
  "The description constant every activation opens with, verbatim.")

(defparameter +description-parallel+
  (concatenate 'string
               "Mark every todo being actively worked "
               "on `in_progress` — several at once when work genuinely runs in parallel (e.g. "
               "concurrent subagents or background commands), one for sequential work; while "
               "work remains, at least one task should be `in_progress`. ")
  "The active-status clause when the deployment allows parallel work.")

(defparameter +description-single+
  (concatenate 'string
               "Keep AT MOST ONE todo `in_progress` at a "
               "time; while work remains, exactly one active task should be `in_progress`. ")
  "The active-status clause when the deployment allows one active task.")

(defparameter +description-tail+
  (concatenate 'string
               "Mark a todo "
               "`completed` the moment it is done (do not batch completions), and allow no "
               "`in_progress` item only once all work is complete. Skip the list for trivial "
               "single-step tasks. Statuses: `pending` (not started), `in_progress` (being "
               "worked on now), `completed` (finished).")
  "The description constant every activation closes with, verbatim.")

(defun todo-write-description (allow-parallel)
  "The model-facing description for one activation.

ALLOW-PARALLEL decides the one clause that varies, because it is the only
instruction the parallel policy changes."
  (concatenate 'string
               +description-head+
               (if allow-parallel +description-parallel+ +description-single+)
               +description-tail+))

;;; ---------------------------------------------------------------------------
;;; Validating and canonicalizing the model-supplied list
;;; ---------------------------------------------------------------------------

(defun %to-todo-list (raw allow-parallel)
  "Validate the constraints the parameter schema cannot express and build the
canonical item list.

RAW is the schema-checked array of `{content, status}' objects.  Content is
trimmed and must be non-empty and unique; at most one item may be `in_progress'
unless ALLOW-PARALLEL.  The registry has already enforced the status enum and
rejected unknown item keys (`additionalProperties: false'), so the logged snapshot
equals what the model believes it wrote.  Answers a list of the canonical
string-keyed items, or signals TOOL-TODO-INVALID-ARGUMENT-ERROR."
  (let ((todos '())
        (seen '())
        (active 0))
    (loop for item across raw
          for content = (%trim (json-object-field item "content"))
          do (when (zerop (length content))
               (error 'tool-todo-invalid-argument-error
                      :message "invalid todo: `content` must be a non-empty string"))
             (when (member content seen :test #'equal)
               (error 'tool-todo-invalid-argument-error
                      :message (format nil "invalid todos: duplicate content ~a"
                                       (json-stringify content))))
             (push content seen)
             (let ((status (json-object-field item "status")))
               (when (equal status "in_progress")
                 (incf active))
               (setf todos (append todos (list (list "content" content
                                                     "status" status))))))
    (when (and (not allow-parallel) (> active 1))
      (error 'tool-todo-invalid-argument-error
             :message (format nil "invalid todos: at most one task may be in_progress (got ~d)"
                              active)))
    todos))

(defun %status-count (todos status)
  "How many of TODOS carry STATUS."
  (count status todos :key (lambda (item) (json-object-field item "status"))
                      :test #'equal))

;;; ---------------------------------------------------------------------------
;;; The `todos' projection
;;; ---------------------------------------------------------------------------

(defparameter +todos-projection-schema+
  (schemastery:schema-union
   (list (schemastery:schema-const 'null)
         (schemastery:schema-array
          (schemastery:schema-object
           (list "content" (schemastery:schema-string)
                 "status" (schemastery:schema-union
                           (list (schemastery:schema-const "pending")
                                 (schemastery:schema-const "in_progress")
                                 (schemastery:schema-const "completed"))))))))
  "The `todos' projection's state and wire schema: the whole current list, or the
schemastery null sentinel before the first write.

Both the state schema and the wire-view schema, because the standalone-plan fold's
served value is its own state.  The `null' is the symbol the JSON model spells a
stated null with, so an initial or cleared plan is a value a client can tell from
the empty list.")

(defun %todos-apply (state event)
  "The `todos' fold's transition for one committed EVENT.

A `todo/write' carries the complete replacement list, so the fold is last-wins.  A
`turn/start' clears the standing plan — `turn/end' deliberately keeps the finished
checklist visible.  Every other event answers the SAME state reference, which is
what produces no downstream work."
  (let ((type (event-type event)))
    (cond ((eq type :todo/write) (todo-write-event-todos event))
          ((eq type :turn/start) 'null)
          (t state))))

(defparameter +todos-projection-definition+
  (make-projection-definition
   :key "todos"
   :state-schema +todos-projection-schema+
   :init (lambda (header inherited-event-count)
           (declare (ignore header inherited-event-count))
           'null)
   :apply #'%todos-apply
   :wire-view-schema +todos-projection-schema+
   :wire-view #'identity
   :state-version 2)
  "The `todos' projection unit: the latest whole `todo/write' list, last-wins.

STATE-VERSION 2, as upstream's is: it is the persisted-cache invalidation version,
so a row written by an older fold is discarded rather than forward-applied into
garbage.")

;;; ---------------------------------------------------------------------------
;;; The tool's schema
;;; ---------------------------------------------------------------------------

(defun %described (schema description)
  "SCHEMA with a model-facing DESCRIPTION appended when one is given."
  (if description
      (append schema (list "description" description))
      schema))

(defun %todo-item-schema (content-description status-description)
  "The `{content, status}' item object, as the author value-schema DSL spells it.

The two descriptions are the argument contract's only; the output declaration
states neither, as upstream's does."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "content" (%described (list "type" "string" "required" t)
                                    content-description)
              "status" (%described (list "type" "string" "required" t
                                         "enum" (copy-seq +todo-statuses+))
                                   status-description))))

(defun %todo-write-parameters ()
  "The `todo_write' argument contract."
  (list "todos"
        (list "type" "array" "required" t
              "description" "The COMPLETE task list, replacing any previous list."
              "items" (%todo-item-schema
                       "What the task is — a short imperative line."
                       "pending (not started) | in_progress (now) | completed (done)."))))

(defun %todo-write-output-schema ()
  "The `todo_write' result contract: the canonical list plus its three counts."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "todos"
              (list "type" "array" "required" t
                    "items" (%todo-item-schema nil nil))
              "counts"
              (list "type" "object" "additionalProperties" nil "required" t
                    "properties"
                    (list "pending" (list "type" "integer" "required" t)
                          "inProgress" (list "type" "integer" "required" t)
                          "completed" (list "type" "integer" "required" t))))))

;;; ---------------------------------------------------------------------------
;;; The tool's body
;;; ---------------------------------------------------------------------------

(defun %render-todo-write (args value)
  "Render one successful result as the one-line count summary."
  (declare (ignore args))
  (let ((counts (json-object-field value "counts")))
    (vector (list :type :text
                  :text (format nil "Updated todo list: ~a pending, ~a in progress, ~a completed."
                                (json-object-field counts "pending")
                                (json-object-field counts "inProgress")
                                (json-object-field counts "completed"))))))

(defun %execute-todo-write (args exec allow-parallel)
  "Validate ARGS, append the snapshot to the calling agent's session, and answer
the canonical result.

The value constraints are checked before the agent, so a malformed list is refused
even by an agentless caller; a valid list from an agentless caller is refused
because there is no session to own it."
  (let* ((todos (%to-todo-list (json-object-field args "todos") allow-parallel))
         (agent (execution-agent exec)))
    (unless agent
      (error 'tool-todo-agent-required-error
             :message "todo_write requires an owning agent session"))
    (session-append (agent-session agent) :todo/write
                    (list :todos (coerce todos 'vector)))
    (list "todos" (coerce todos 'vector)
          "counts" (list "pending" (%status-count todos "pending")
                         "inProgress" (%status-count todos "in_progress")
                         "completed" (%status-count todos "completed")))))

(defun %present-todo-write-call (args)
  "Pending-call presentation: a generic card titled `Update todo list' whose raw
input is the whole submitted list."
  (list :card :generic
        :title "Update todo list"
        :kind :other
        :raw-input (json-object-field args "todos")))

(defun %todo-write-tool (allow-parallel)
  "Build the registry-ready `todo_write' definition for the deployment policy."
  (define-tool
   (list :name +todo-write-tool-name+
         :description (todo-write-description allow-parallel)
         :parameters (%todo-write-parameters)
         :output (list :schema (%todo-write-output-schema)
                       :render #'%render-todo-write)
         :execute (lambda (args exec)
                    (%execute-todo-write args exec allow-parallel))
         :present-call #'%present-todo-write-call)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun apply-tool-todo (ctx config)
  "Register the `todos' projection and the `todo_write' tool.

Both registrations land on CTX's fiber, so unloading the plugin withdraws them
together.  The deployment policy decides the description and whether a call marking
several items `in_progress' is accepted."
  (let ((allow-parallel (and (getf config :allow-parallel-in-progress) t))
        (registry (cordis:context-get ctx +session-projections-service-name+))
        (tools (cordis:context-get ctx +tool-runtime-service-name+)))
    (session-projection-registry-register registry ctx +todos-projection-definition+)
    (tool-runtime-register tools ctx (%todo-write-tool allow-parallel))
    nil))

(cordis:defplugin-class tool-todo () ()
  :inject +tool-todo-inject+
  :config #'validate-config)

(defmethod cordis:activate ((plugin tool-todo) scope)
  "Register the model-facing `todo_write' tool and the `todos' projection.

The inject list makes activation conditional on the tool registry and the
projection registry, and the config schema states the parallel policy a deployment
must supply."
  (declare (ignore scope))
  (apply-tool-todo (cordis:lifecycle-plugin-ctx plugin)
                   (cordis:lifecycle-plugin-config plugin)))
