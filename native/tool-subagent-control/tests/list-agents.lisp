;;;; list-agents.lisp --- the `list_agents' discovery tool's cases
;;;;
;;;; Port of `list-agents.spec.ts'.  The subject is a thin model-facing adapter,
;;;; so what a case pins is the definition the model sees, the projection of a
;;;; service row into a model-facing entry, and the seam call that produced the
;;;; rows.  The two listings are replaced through their own function cells, which
;;;; is where the tool reaches for them, and the live Agent registry is real: the
;;;; status a case asserts is the one an Agent actually carries.

(in-package #:eikonal.harness.native.tool-subagent-control/tests)

(def-suite list-agents-suite
  :description "The list_agents discovery tool: its model-facing shape, its row projection, and its renderer.")

(in-suite list-agents-suite)

(defclass test-agent (agent) ()
  (:documentation
   "A live Agent over one session, with the members this module never reads unbound."))

(defstruct list-fixture ctx caller children descendants children-calls descendant-calls)

(defun list-agents-agent (fixture id &optional status)
  "One Agent named ID in FIXTURE's context, registered when STATUS is asked for."
  (let* ((ctx (list-fixture-ctx fixture))
         (agent (make-instance 'test-agent :id id :session (session-create id) :ctx ctx)))
    (when status
      (setf (agent-status agent) status)
      (agent-registry-enter (cordis:context-get ctx +agents-service-name+) agent nil))
    agent))

(defmacro with-list-agents-fixture ((fixture) &body body)
  "Run BODY over a context with the tool registry, a live Agent registry, a
placeholder subagent service, and both listings replaced by FIXTURE's canned rows.

Each listing records the call it received, which is how a case observes the
durable id and the signal the tool scanned under."
  `(let* ((children-original
            (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-children))
          (descendants-original
            (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-descendants))
          (,fixture (make-list-fixture :ctx (cordis:make-context))))
     (unwind-protect
          (progn
            (cordis:context-provide (list-fixture-ctx ,fixture) +subagents-service-name+
                                    (list :placeholder t))
            (mount-agent-loop-test-dependencies (list-fixture-ctx ,fixture))
            (setf (list-fixture-caller ,fixture) (list-agents-agent ,fixture "caller")
                  (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-children)
                  (lambda (runtime parent signal)
                    (declare (ignore runtime))
                    (push (list parent signal) (list-fixture-children-calls ,fixture))
                    (list-fixture-children ,fixture))
                  (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-descendants)
                  (lambda (runtime parent signal)
                    (declare (ignore runtime))
                    (push (list parent signal) (list-fixture-descendant-calls ,fixture))
                    (list-fixture-descendants ,fixture)))
            ,@body)
       (setf (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-children)
             children-original
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-list-descendants)
             descendants-original))))

(defun continuable-row (id label &key parent depth)
  "One continuable child's service row, with its durable position when asked."
  (append (list :kind :child :id id :mode :continuable :label label
                :activity :running :has-children nil)
          (when parent (list :parent-id parent :depth depth))))

(defun one-shot-row (id label)
  "One one-shot child's service row."
  (list :kind :child :id id :mode :one-shot :label label
        :activity :running :has-children nil))

(defun diagnostic-row (id reason &key parent depth)
  "One unreadable candidate's diagnostic row, with its position when asked."
  (append (list :kind :diagnostic :id id :reason reason)
          (when parent (list :parent-id parent :depth depth))))

(defun list-agents-definition (fixture)
  "The `list_agents' definition over FIXTURE's context."
  (let ((ctx (list-fixture-ctx fixture)))
    (list-agents-tool-definition
     ctx
     (cordis:context-get ctx +subagents-service-name+)
     (cordis:context-get ctx +agents-service-name+))))

(defun execute-list-agents (fixture arguments &key agent signal)
  "Call the definition's body with ARGUMENTS, as the registry would.

AGENT defaults to the fixture's caller, so only the no-caller case states NIL."
  (funcall (json-object-field (list-agents-definition fixture) "execute")
           arguments
           (list :agent (if (eq agent :none) nil (or agent (list-fixture-caller fixture)))
                 :signal signal)))

(defun render-list-agents (fixture arguments entries)
  "Call the definition's renderer with ARGUMENTS and ENTRIES, as the registry would."
  (funcall (json-object-field (json-object-field (list-agents-definition fixture) "output")
                              "render")
           arguments entries))

(defun renderer-text (blocks)
  "The text of the single text block BLOCKS carries."
  (is (= 1 (length blocks)) "one content block")
  (let ((block (aref blocks 0)))
    (is (eq :text (getf block :type)))
    (getf block :text)))

(defun entry-named (entries id)
  "The projected entry named ID, or NIL when the projection omitted it."
  (find id entries :key (lambda (entry) (json-object-field entry "id")) :test #'string=))

(defun projected (fixture &key scope)
  "The entries a call in SCOPE answers with, as a list."
  (coerce (execute-list-agents fixture (if scope (list "scope" scope) +empty-object+))
          'list))

(test the-list-agents-definition-is-the-model-facing-shape
  (with-list-agents-fixture (fixture)
    (let* ((definition (list-agents-definition fixture))
           (parameters (json-object-field definition "parameters"))
           (scope (json-object-field (json-object-field parameters "properties") "scope"))
           (schema (json-object-field (json-object-field definition "output") "schema"))
           (variants (json-object-field (json-object-field schema "items") "oneOf")))
      (is (string= +list-agents-tool-name+ (json-object-field definition "name")))
      (is (search "not a delivery promise" (json-object-field definition "description")))
      ;; The scope is a closed set, and it is the only parameter.
      (is (equal '("children" "descendants") (coerce (json-object-field scope "enum") 'list)))
      (is (string= "string" (json-object-field scope "type")))
      ;; The answer is an array of the two closed entry kinds, so a consumer
      ;; knows exactly what it may read.
      (is (string= "array" (json-object-field schema "type")))
      (is (= 2 (length variants)))
      (is (every (lambda (variant)
                   (null (json-object-field variant "additionalProperties")))
                 (coerce variants 'list))))))

(test children-scope-projects-continuable-rows-and-refines-each-status
  (with-list-agents-fixture (fixture)
    ;; Three live states: an active driver, a resident Agent between turns, and
    ;; a child with no live Agent at all.
    (list-agents-agent fixture "running-child" :running)
    (list-agents-agent fixture "idle-child" :idle)
    (setf (list-fixture-children fixture)
          (list (continuable-row "running-child" "worker")
                (continuable-row "idle-child" "waiting")
                (continuable-row "ready-child" "cold")
                (one-shot-row "one-shot-child" "single")))
    (let ((entries (projected fixture)))
      ;; The one-shot child cannot be continued, so it is not offered; the
      ;; continuable rows answer the live registry's status.
      (is (= 3 (length entries)))
      (is (null (entry-named entries "one-shot-child")))
      (is (string= "running" (json-object-field (entry-named entries "running-child") "status")))
      (is (string= "idle" (json-object-field (entry-named entries "idle-child") "status")))
      ;; No live Agent remains, so the row is resumable rather than a collected
      ;; result.
      (is (string= "ready" (json-object-field (entry-named entries "ready-child") "status")))
      (is (string= "worker" (json-object-field (entry-named entries "running-child") "label")))
      ;; A direct child states no position at all.
      (is (null (json-object-field (entry-named entries "running-child") "parent")))
      (is (null (json-object-field (entry-named entries "running-child") "depth")))
      ;; The scan ran over exactly the calling agent's own session.
      (is (string= "caller" (first (first (list-fixture-children-calls fixture)))))
      (is (null (list-fixture-descendant-calls fixture))))))

(test children-scope-reports-unreadable-candidates-as-diagnostics
  (with-list-agents-fixture (fixture)
    (setf (list-fixture-children fixture)
          (list (diagnostic-row "broken-child" :corrupt)))
    (let ((entries (projected fixture)))
      (is (= 1 (length entries)))
      (is (string= "diagnostic" (json-object-field (first entries) "kind")))
      ;; The wire vocabulary is lowercase even though the row's reason is a keyword.
      (is (string= "corrupt" (json-object-field (first entries) "reason"))))))

(test descendants-scope-carries-the-durable-parent-and-depth
  (with-list-agents-fixture (fixture)
    (setf (list-fixture-descendants fixture)
          (list (continuable-row "grand-child" "deep" :parent "root" :depth 2)
                (one-shot-row "one-shot-child" "single")
                (diagnostic-row "broken-child" :unavailable :parent "root" :depth 1)))
    (let ((entries (projected fixture :scope "descendants")))
      ;; The one-shot child is still omitted; the diagnostic keeps its position.
      (is (= 2 (length entries)))
      (is (string= "root" (json-object-field (entry-named entries "grand-child") "parent")))
      (is (= 2 (json-object-field (entry-named entries "grand-child") "depth")))
      (is (string= "unavailable" (json-object-field (entry-named entries "broken-child") "reason")))
      (is (= 1 (json-object-field (entry-named entries "broken-child") "depth")))
      ;; The tree walk is the seam call this scope makes.
      (is (null (list-fixture-children-calls fixture)))
      (is (= 1 (length (list-fixture-descendant-calls fixture)))))))

(test the-scope-defaults-to-direct-children
  (with-list-agents-fixture (fixture)
    (setf (list-fixture-children fixture) (list (continuable-row "child" "worker"))
          (list-fixture-descendants fixture) (list (continuable-row "grand-child" "deep"
                                                                    :parent "root" :depth 2)))
    ;; No scope is the documented default, not an error.
    (is (string= "child" (json-object-field (first (projected fixture)) "id")))
    ;; A scope outside the closed set is refused by the schema before the body
    ;; runs, which is why the projection needs no unreachable default branch.
    (signals error
      (execute-list-agents fixture (list "scope" "siblings")))
    (is (= 1 (length (list-fixture-children-calls fixture))))))

(test the-renderer-states-one-line-per-entry-and-the-scope-s-position
  (with-list-agents-fixture (fixture)
    (list-agents-agent fixture "running-child" :running)
    (setf (list-fixture-children fixture)
          (list (continuable-row "running-child" "worker")))
    (let ((children (projected fixture)))
      ;; A children row never renders a position, because the scope did not ask.
      (is (string= "running-child [running] — worker"
                   (renderer-text (render-list-agents fixture +empty-object+ children)))))
    (setf (list-fixture-descendants fixture)
          (list (continuable-row "grand-child" "deep" :parent "root" :depth 2)
                (diagnostic-row "broken-child" :unsupported :parent "root" :depth 1)))
    (let ((descendants (projected fixture :scope "descendants")))
      (is (string= (concatenate 'string
                                "grand-child [ready] parent=root depth=2 — deep"
                                (string #\Newline)
                                "broken-child [diagnostic: unsupported] parent=root depth=1")
                   (renderer-text (render-list-agents fixture (list "scope" "descendants")
                                                      descendants)))))
    ;; An empty catalog says so instead of rendering nothing.
    (is (string= "(no subagents)"
                 (renderer-text (render-list-agents fixture +empty-object+ (vector)))))))

(test list-agents-refuses-a-caller-with-no-agent
  (with-list-agents-fixture (fixture)
    (setf (list-fixture-children fixture) (list (continuable-row "child" "worker")))
    ;; A caller with no session has no children to list, so the call is refused
    ;; rather than answered for a guessed parent.
    (signals error
      (execute-list-agents fixture +empty-object+ :agent :none))
    (is (null (list-fixture-children-calls fixture)))))

(test list-agents-watches-the-call-s-signal
  (with-list-agents-fixture (fixture)
    (let ((signal (list :stub-signal t)))
      (setf (list-fixture-children fixture) '())
      (execute-list-agents fixture +empty-object+ :signal signal)
      ;; The scan observes the call's own signal rather than finishing a slow
      ;; catalog after cancellation.
      (is (eq signal (second (first (list-fixture-children-calls fixture))))))))

(test the-plugin-registers-the-discovery-tool
  (with-list-agents-fixture (fixture)
    ;; A duplicate or reserved name would be refused by the registry, so a
    ;; disposer is what a successful registration answers.
    (let* ((ctx (list-fixture-ctx fixture))
           (disposer (apply-tool-subagent-list-agents
                      ctx
                      (cordis:context-get ctx +tool-runtime-service-name+)
                      (cordis:context-get ctx +subagents-service-name+)
                      (cordis:context-get ctx +agents-service-name+))))
      (is (functionp disposer)))))
