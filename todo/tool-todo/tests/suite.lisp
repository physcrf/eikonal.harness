;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `tests/tool-todo.spec.ts' (the bulk of the cases) and
;;;; `tests/projection.spec.ts' (the `todos' projection provider).  `MOUNT' drives
;;;; the real plugin over the real tool registry, the real projection registry, and
;;;; a real `agent' backed by a real `session', so the append the tool makes is
;;;; observable on a genuine session log.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Execution is synchronous
;;;;     `await ctx.tools.execute(...)' is a plain call, and the tool's
;;;;     `Promise.resolve' is the value itself.  An agent is a real `agent'
;;;;     instance whose session is created detached, which is what the original's
;;;;     object-literal stub stands in for.
;;;;   `tests/integration.spec.ts' is NOT ported
;;;;     Its cases drive a scripted model through `dsh-agent-loop' and its
;;;;     `dsh-agent-loop-testkit' mock adapter.  That composition is not needed to
;;;;     exercise this tool — `MOUNT' reaches the same body directly — so the
;;;;     loop-level cases are omitted rather than reconstructed.
;;;;   `tests/loader-composition.spec.ts' is NOT ported
;;;;     Its cases boot a real `cordis.yml' through `dsh-cordis-plugin-loader' and
;;;;     `dsh-cordis-plugin-include'.  The loader is not composed in this port's
;;;;     tests, and the plugin's `name'/`inject' facts it pins are asserted here
;;;;     through the plugin spec, as the sibling suites do.
;;;;   `tests/invariant.spec.ts' is NOT ported
;;;;     It drives `dsh-invariants', which this repository does not carry; the
;;;;     module's own `invariant.ts' is omitted for the same reason.
;;;;   The `todo/write' event cases run over a detached session
;;;;     The original's fourth `describe' block reads `Session.create(...)'
;;;;     directly.  The port does the same with `SESSION-CREATE', because the log
;;;;     mechanics it pins are the session's, not the tool's.

(in-package #:eikonal.harness.todo.tool-todo/tests)

(def-suite tool-todo-suite
  :description "The model-facing todo_write tool and the todos projection: registration, execution, policy, and the folded list.")

(in-suite tool-todo-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions and small readers
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun field (object name)
  "NAME's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object name))

(defun stated (object name)
  "Whether the wire OBJECT carries NAME at all."
  (nth-value 1 (json-object-field object name)))

(defun result-text (result)
  "The model-facing text of a tool RESULT."
  (getf (aref (getf result :content) 0) :text))

(defun result-code (result)
  "The stable code a failed tool RESULT carries, or NIL when it succeeded."
  (getf (getf (getf result :error) :info) :code))

(defun property-names (properties)
  "The property names of a compiled parameter object, in declaration order."
  (loop for (key) on properties by #'cddr collect key))

;;; ---------------------------------------------------------------------------
;;; Wire fixtures
;;; ---------------------------------------------------------------------------

(defun todo (content status)
  "One canonical todo item, as the wire spells it."
  (list "content" content "status" status))

(defun todos (&rest items)
  "ITEMS as the wire array of todo items."
  (coerce items 'vector))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defvar *tool-signal* (make-abort-signal)
  "The one cancellation signal every test call shares.")

(defvar *call-counter* 0
  "Makes every tool call id this run mints distinct.")

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint-call ()
  "A fresh tool call id."
  (format nil "call-~d" (incf *call-counter*)))

(defun mint-session (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX and answer its fiber, re-signalling a failed load."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-error fiber))
    fiber))

(defun mount (&key (allow-parallel t))
  "Mount the prompt registry, the tool registry, the projection registry, and the
todo tool; answer the context."
  (let ((ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (plug ctx 'session-projection-registry)
    (plug ctx 'tool-todo (list :allow-parallel-in-progress allow-parallel))
    ctx))

(defun tools-of (ctx)
  "The tool registry mounted on CTX."
  (context-get ctx +tool-runtime-service-name+))

(defun registry-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun schema-of (ctx name)
  "The registered schema named NAME, or NIL."
  (find name (tool-runtime-schemas (tools-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun schema-names (ctx)
  "The registered tool names, as a list."
  (map 'list (lambda (schema) (getf schema :name)) (tool-runtime-schemas (tools-of ctx))))

(defun description-of (ctx)
  "The `todo_write' description CTX's registry advertises.

`schema-of' answers the registry's own schema record, whose members are keywords,
not the wire definition `tool-runtime-get' answers."
  (getf (schema-of ctx +todo-write-tool-name+) :description))

(defun agent-with-session (ctx &optional (id "parent-1"))
  "A real `agent' backed by a detached session, which the tool reads."
  (let ((session (session-create id)))
    (make-instance 'agent
                   :id (session-id session)
                   :session session
                   :inbox (make-instance 'inbox)
                   :status :idle
                   :ctx ctx)))

(defun call-todo (ctx args &optional agent)
  "Execute one `todo_write' call, with AGENT as the owning agent when given."
  (tool-runtime-execute
   (tools-of ctx)
   (append (list :signal *tool-signal*
                 :call-id (mint-call)
                 :name +todo-write-tool-name+
                 :arguments args)
           (when agent (list :agent agent)))))

(defun last-todo-event (session)
  "The most recent `todo/write' event in SESSION, or NIL."
  (find :todo/write (session-events session) :key #'event-type :from-end t))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-a-todo-write-tool-whose-schema-is-an-array-of-content-status
  (let* ((ctx (mount))
         (schema (schema-of ctx +todo-write-tool-name+))
         (props (field (getf schema :parameters) "properties"))
         (todos (field props "todos"))
         (item-props (field (field todos "items") "properties")))
    (is (not (null schema)))
    (is (equal '("todos") (property-names props)))
    (is (equal "array" (field todos "type")))
    (is (equal '("content" "status") (sort (property-names item-props) #'string<)))
    (is (same (todos "pending" "in_progress" "completed")
              (field (field item-props "status") "enum")))))

(test unregisters-the-tool-when-its-contributing-fiber-is-disposed
  (let ((ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (plug ctx 'session-projection-registry)
    (let ((fiber (plug ctx 'tool-todo (list :allow-parallel-in-progress t))))
      (is (member +todo-write-tool-name+ (schema-names ctx) :test #'equal))
      (fiber-dispose fiber)
      (is (not (member +todo-write-tool-name+ (schema-names ctx) :test #'equal))))))

(test has-the-plugin-shape-loaders-read-name-inject-and-the-callback
  (let ((spec (find-plugin-by-name +tool-todo-name+)))
    (is (not (null spec)))
    (is (equal +tool-todo-name+ (plugin-spec-name spec)))
    (is (same +tool-todo-inject+ (plugin-spec-inject spec)))
    (is (functionp (plugin-spec-callback spec)))))

;;; ---------------------------------------------------------------------------
;;; Execution through the real registry
;;; ---------------------------------------------------------------------------

(test appends-a-todo-write-event-carrying-the-whole-list
  (let* ((ctx (mount))
         (agent (agent-with-session ctx "writer"))
         (items (todos (todo "plan" "in_progress") (todo "build" "pending")))
         (result (call-todo ctx (list "todos" items) agent)))
    (is (not (getf result :is-error)))
    (is (same (getf result :value)
              (list "todos" items
                    "counts" (list "pending" 1 "inProgress" 1 "completed" 0))))
    (is (search "1 pending, 1 in progress, 0 completed" (result-text result)))
    (is (same (getf (event-data (last-todo-event (agent-session agent))) :todos) items))))

(test stores-the-trimmed-content-the-dedupe-key-not-the-raw-input
  (let* ((ctx (mount))
         (agent (agent-with-session ctx "trim"))
         (result (call-todo ctx (list "todos" (todos (todo "  plan the work  " "pending")))
                            agent)))
    (is (not (getf result :is-error)))
    (is (same (getf (event-data (last-todo-event (agent-session agent))) :todos)
              (todos (todo "plan the work" "pending"))))))

(test replaces-the-list-on-a-second-call-last-write-wins-on-the-log
  (let* ((ctx (mount))
         (agent (agent-with-session ctx "writer-2")))
    (call-todo ctx (list "todos" (todos (todo "a" "pending"))) agent)
    (call-todo ctx (list "todos" (todos (todo "a" "completed") (todo "b" "in_progress")))
               agent)
    (is (same (getf (event-data (last-todo-event (agent-session agent))) :todos)
              (todos (todo "a" "completed") (todo "b" "in_progress"))))))

(test accepts-several-in-progress-items-at-once-parallel-work
  (let* ((ctx (mount))
         (agent (agent-with-session ctx "parallel"))
         (items (todos (todo "run subagent a" "in_progress")
                       (todo "run subagent b" "in_progress")
                       (todo "merge results" "pending")))
         (result (call-todo ctx (list "todos" items) agent)))
    (is (not (getf result :is-error)))
    (is (same (getf result :value)
              (list "todos" items
                    "counts" (list "pending" 1 "inProgress" 2 "completed" 0))))
    (is (same (getf (event-data (last-todo-event (agent-session agent))) :todos) items))))

(test rejects-a-non-agent-caller-the-list-has-no-owning-session
  (let* ((ctx (mount))
         (result (call-todo ctx (list "todos" (todos (todo "a" "pending"))))))
    (is (getf result :is-error))
    (is (search "owning agent session" (result-text result)))
    (is (equal "TODO_TOOL_AGENT_REQUIRED" (result-code result)))))

(test presents-the-call-with-a-stable-title-and-the-list-as-raw-input
  (let* ((ctx (mount))
         (definition (tool-runtime-get (tools-of ctx) +todo-write-tool-name+))
         (items (todos (todo "a" "pending"))))
    (is (same (funcall (field definition "present-call") (list "todos" items))
              (list :card :generic :title "Update todo list" :kind :other
                    :raw-input items)))))

;;; ---------------------------------------------------------------------------
;;; Argument validation before execute
;;; ---------------------------------------------------------------------------

(test rejects-a-malformed-status-before-execute-runs
  (let* ((ctx (mount))
         (result (call-todo ctx (list "todos" (todos (todo "x" "doing"))))))
    (is (getf result :is-error))
    (is (equal "INVALID_ARGS" (result-code result)))))

(test rejects-a-non-array-todos-argument
  (let* ((ctx (mount))
         (result (call-todo ctx (list "todos" "nope"))))
    (is (getf result :is-error))
    (is (equal "INVALID_ARGS" (result-code result)))))

(test rejects-empty-content-duplicate-content-and-unknown-item-keys
  (dolist (case (list (list (todos (todo "   " "pending")) "non-empty")
                      (list (todos (todo "dup" "pending") (todo "dup" "completed")) "duplicate")
                      (list (vector (append (todo "a" "pending") (list "children" (vector))))
                            "not a declared property")))
    (let* ((ctx (mount))
           (result (call-todo ctx (list "todos" (first case)))))
      (is (getf result :is-error))
      (is (search (second case) (result-text result))))))

;;; ---------------------------------------------------------------------------
;;; allowParallelInProgress is deployment policy
;;; ---------------------------------------------------------------------------

(defun parallel-list ()
  "The very list the single-active policy rejects."
  (todos (todo "run subagent a" "in_progress") (todo "run subagent b" "in_progress")))

(test false-rejects-a-call-marking-several-items-in-progress
  (let* ((ctx (mount :allow-parallel nil))
         (agent (agent-with-session ctx "single-active"))
         (result (call-todo ctx (list "todos" (parallel-list)) agent)))
    (is (getf result :is-error))
    (is (search "at most one task may be in_progress" (result-text result)))
    ;; A rejected call must not reach the durable log.
    (is (not (find :todo/write (session-events (agent-session agent)) :key #'event-type)))))

(test false-still-accepts-one-active-item
  (let* ((ctx (mount :allow-parallel nil))
         (agent (agent-with-session ctx "single-active-ok"))
         (result (call-todo ctx (list "todos"
                                      (todos (todo "run subagent a" "in_progress")
                                             (todo "run subagent b" "pending")))
                            agent)))
    (is (not (getf result :is-error)))))

(test true-accepts-the-very-list-false-rejects
  (let* ((ctx (mount :allow-parallel t))
         (agent (agent-with-session ctx "parallel-ok"))
         (result (call-todo ctx (list "todos" (parallel-list)) agent)))
    (is (not (getf result :is-error)))))

(test commands-the-model-to-keep-at-most-one-active-or-several-when-parallel
  (let ((single (mount :allow-parallel nil))
        (parallel (mount :allow-parallel t)))
    (is (search "Keep AT MOST ONE todo `in_progress`" (description-of single)))
    (is (not (search "several at once" (description-of single))))
    (is (search "several at once when work genuinely runs in parallel"
                (description-of parallel)))
    (is (not (search "AT MOST ONE" (description-of parallel))))))

;;; ---------------------------------------------------------------------------
;;; The `todo/write' event
;;; ---------------------------------------------------------------------------

(test appends-the-whole-list-snapshot-and-isolates-the-log-from-later-mutation
  (let ((session (session-create (mint-session "t1"))))
    (session-append session :turn/start (list :turn 1))
    (let ((items (todos (todo "plan the work" "in_progress")
                        (todo "write the code" "pending"))))
      (session-append session :todo/write (list :todos items))
      (let ((event (last-todo-event session)))
        (is (eq :todo/write (event-type event)))
        (is (same (getf (event-data event) :todos)
                  (todos (todo "plan the work" "in_progress")
                         (todo "write the code" "pending"))))
        (setf (aref items 0) (todo "changed" "completed"))
        (is (same (getf (event-data event) :todos)
                  (todos (todo "plan the work" "in_progress")
                         (todo "write the code" "pending"))))))))

(test is-last-write-wins-the-current-list-is-the-most-recent-todo-write
  (let ((session (session-create (mint-session "t2"))))
    (session-append session :turn/start (list :turn 1))
    (session-append session :todo/write (list :todos (todos (todo "first" "pending"))))
    (session-append session :todo/write
                    (list :todos (todos (todo "first" "completed")
                                        (todo "second" "in_progress"))))
    (is (same (getf (event-data (last-todo-event session)) :todos)
              (todos (todo "first" "completed") (todo "second" "in_progress"))))))

(test does-not-add-a-derived-message-or-surface-node
  (let ((session (session-create (mint-session "t3"))))
    (session-append session :turn/start (list :turn 1))
    (session-append session :user/message
                    (create-user-message (vector (list :type :text :text "q"))
                                         (list :kind :user))
                    :surface-op :append)
    (let ((before (length (session-derive-messages session))))
      (let ((event (session-append session :todo/write
                                   (list :todos (todos (todo "a task" "pending"))))))
        (is (= before (length (session-derive-messages session))))
        (is (not (find (event-seq event)
                       (surface-manager-nodes (session-surface session)))))))))

(test round-trips-through-a-seeded-replay
  (let ((original (session-create (mint-session "t4"))))
    (session-append original :turn/start (list :turn 1))
    (session-append original :todo/write (list :todos (todos (todo "only" "completed"))))
    (session-append original :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((replayed (session-create (mint-session "t4-replay")
                                    :seed (session-events original))))
      (is (same (getf (event-data (last-todo-event replayed)) :todos)
                (todos (todo "only" "completed")))))))

;;; ---------------------------------------------------------------------------
;;; The `todos' projection provider
;;; ---------------------------------------------------------------------------

(defun projection-harness (&key (with-tool t))
  "Mount the registries and, optionally, the todo tool; create a session."
  (let ((ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (plug ctx 'session-projection-registry)
    (when with-tool
      (plug ctx 'tool-todo (list :allow-parallel-in-progress t)))
    (list :ctx ctx :session (session-create (mint-session "proj")))))

(defun seed-message (session)
  "One paginable message so the tail page is non-degenerate."
  (session-append session :user/message
                  (create-user-message (vector (list :type :text :text "hi"))
                                       (list :kind :user))
                  :surface-op :append))

(defun tail-projections (ctx session)
  "The consistent projection cut over SESSION."
  (session-projection-registry-snapshot (registry-of ctx) session))

(test the-projection-serves-null-before-the-first-todo-write
  (let* ((h (projection-harness))
         (ctx (getf h :ctx))
         (session (getf h :session)))
    (seed-message session)
    (let ((snapshot (tail-projections ctx session)))
      (is (eq 'null (field (getf snapshot :values) "todos")))
      (is (eql (1- (session-next-seq session)) (getf snapshot :as-of-seq))))))

(test the-projection-serves-the-latest-whole-list-as-of-the-last-event
  (let* ((h (projection-harness))
         (ctx (getf h :ctx))
         (session (getf h :session)))
    (seed-message session)
    (let ((first (todos (todo "a" "pending")))
          (second (todos (todo "a" "completed") (todo "b" "in_progress"))))
      (session-append session :turn/start (list :turn 1))
      (session-append session :todo/write (list :todos first))
      (session-append session :todo/write (list :todos second))
      (let ((snapshot (tail-projections ctx session)))
        (is (same (field (getf snapshot :values) "todos") second))
        (is (eql (1- (session-next-seq session)) (getf snapshot :as-of-seq)))))))

(test the-projection-clears-the-standing-plan-on-the-next-turn-start
  (let* ((h (projection-harness))
         (ctx (getf h :ctx))
         (session (getf h :session)))
    (seed-message session)
    (let ((items (todos (todo "done" "completed"))))
      (session-append session :turn/start (list :turn 1))
      (session-append session :todo/write (list :todos items))
      (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
      (is (same (field (getf (tail-projections ctx session) :values) "todos") items))
      (session-append session :turn/start (list :turn 2))
      (let ((cleared (tail-projections ctx session)))
        (is (eq 'null (field (getf cleared :values) "todos")))
        (is (eql (1- (session-next-seq session)) (getf cleared :as-of-seq)))))))

(test has-no-todos-key-when-tool-todo-is-not-composed
  (let* ((h (projection-harness :with-tool nil))
         (ctx (getf h :ctx))
         (session (getf h :session)))
    (seed-message session)
    (let ((values (getf (tail-projections ctx session) :values)))
      (is (or (eq values +empty-object+) (not (stated values "todos")))))))

(test drops-the-key-when-the-tool-todo-fiber-unloads
  (let* ((h (projection-harness :with-tool nil))
         (ctx (getf h :ctx))
         (session (getf h :session)))
    (seed-message session)
    (let ((fiber (plug ctx 'tool-todo (list :allow-parallel-in-progress t))))
      (is (eq 'null (field (getf (tail-projections ctx session) :values) "todos")))
      (fiber-dispose fiber)
      (is (not (stated (getf (tail-projections ctx session) :values) "todos"))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'tool-todo-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness todo tool suite Common Lisp port~%" passed)
    (unless passed
      (error "The harness todo tool test suite failed."))
    passed))
