;;;; list-agents.lisp --- the `list_agents' discovery tool
;;;;
;;;; Port of `tool-subagent-control/src/list-agents.ts'.
;;;;
;;;; A thin model-facing adapter over the continuable projection of the subagent
;;;; service's `listChildren' and, for the `descendants' scope,
;;;; `listDescendants'.  It stays separately loadable from the root
;;;; `send_message' plugin so a deployment can register continuation delivery
;;;; without exposing discovery — which is why it is its own plugin here too.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The scope is a string, not a union
;;;;     The author schema validates the closed set, so the resolver answers the
;;;;     string the model sent (or `children') and the projection switches on it.
;;;;     `assertNever' has no counterpart: a scope the schema admitted is one of
;;;;     the two, and a request that spells anything else never reaches the
;;;;     execute body through the registry.
;;;;
;;;;   The live registry is read through the agent service
;;;;     `ctx.agents' is `+AGENTS-SERVICE-NAME+', `agents.get(id)' is
;;;;     AGENT-REGISTRY-GET, and the status vocabulary is the Agent's own.
;;;;
;;;;   The projection answers the model-facing array
;;;;     `listChildren' and `listDescendants' answer sequences of rows, so the
;;;;     projection walks whichever sequence it is handed and answers the JSON
;;;;     array the output schema declares.

(in-package #:eikonal.harness.native.tool-subagent-control)

(alexandria:define-constant +list-agents-tool-name+ "list_agents"
  :test #'equalp
  :documentation "The model-facing name of the discovery tool.")

(defparameter +list-agents-description+
  (concatenate 'string
               "List your continuable background subagents by durable id and label. Use it to recall which ones "
               "you started, not to poll for completion — you are told when one finishes. Status comes from the live "
               "registry: running means the agent is working right now, idle means it is loaded but between turns "
               "(it may be waiting on agents it started), and ready means it exists only in storage — resumable, not "
               "terminal, and not a result waiting to be collected; a message send steers a running child at its nearest "
               "step boundary or starts a turn for an idle or ready child, and a direct child remains a message-send "
               "candidate in every status. The snapshot is not a delivery "
               "promise — the control tool performs the authoritative check and may still fail. Children that could "
               "not be read are reported as diagnostics instead of being silently dropped. Scope `descendants` "
               "walks the whole tree below you in stable pre-order, annotating each entry with its durable direct-parent "
               "session id and depth. Only depth-1 entries are message-send candidates; deeper entries are "
               "interrupt candidates only.")
  "The tool's own description, which is where the model learns what a status means.")

(defun resolve-list-agents-request (arguments)
  "The scope one model request names, defaulting to `children'.

The author schema admits exactly `children' and `descendants'; the default is the
original's, applied before anything reads the scope."
  (let ((scope (and arguments (json-object-field arguments "scope"))))
    (if (and (stringp scope) (string= scope "descendants"))
        "descendants"
        "children")))

(defun %list-agents-status (agents id)
  "Refine one candidate's status through the live agent registry.

`running' for an Agent with an active driver, `idle' for a resident Agent between
turns (possibly waiting on Agents it started), and `ready' when no live Agent
remains — which preserves resumability without presenting an inactive
conversation as a terminal result to collect."
  (let ((agent (agent-registry-get agents id)))
    (cond ((null agent) "ready")
          ((eq :running (agent-status agent)) "running")
          (t "idle"))))

(defun %list-agents-position (entry)
  "ENTRY's durable position as model-facing members.

A row of the descendant walk always carries both; a direct child carries
neither, and the caller does not ask."
  (list "parent" (getf entry :parent-id)
        "depth" (getf entry :depth)))

(defun %list-agents-project (agents entry positioned)
  "Project one service row into the model-facing entry, or NIL to omit it.

POSITIONED is whether the row came from the descendant walk, the only walk whose
rows carry a durable direct parent and depth."
  (let ((at (and positioned (%list-agents-position entry))))
    (cond
      ((eq (getf entry :kind) :diagnostic)
       (append (list "kind" "diagnostic"
                     "id" (getf entry :id)
                     ;; The vocabulary is a keyword set here and a lowercase
                     ;; string on the wire, which is what the model reads.
                     "reason" (string-downcase (symbol-name (getf entry :reason))))
               at))
      ;; A one-shot child cannot be continued by `send_message', so the model
      ;; never selects one; discovery still traversed it for its descendants.
      ((not (eq (getf entry :mode) :continuable)) nil)
      (t (append (list "kind" "child"
                       "id" (getf entry :id)
                       "label" (or (getf entry :label) "")
                       "status" (%list-agents-status agents (getf entry :id)))
                 at)))))

(defun %list-agents-entries (agents entries positioned)
  "ENTRIES projected and filtered, as the JSON array the tool answers with."
  (coerce (loop for entry in (coerce entries 'list)
                for projected = (%list-agents-project agents entry positioned)
                when projected collect projected)
          'vector))

(defun %list-agents-render (arguments entries)
  "The `list_agents' text: one line per entry, or the empty catalog's marker.

The scope, not the entry, decides whether a position renders: a descendants row
always carries one and a children row never does."
  (if (zerop (length entries))
      "(no subagents)"
      (let ((positioned (string= "descendants" (resolve-list-agents-request arguments))))
        (with-output-to-string (out)
          (loop for entry across (coerce entries 'vector)
                for first = t then nil
                do (unless first (write-char #\Newline out))
                   (let ((at (if positioned
                                 (format nil " parent=~a depth=~a"
                                         (json-object-field entry "parent")
                                         (json-object-field entry "depth"))
                                 "")))
                     (if (string= "child" (json-object-field entry "kind"))
                         (format out "~a [~a]~a — ~a"
                                 (json-object-field entry "id")
                                 (json-object-field entry "status")
                                 at
                                 (json-object-field entry "label"))
                         (format out "~a [diagnostic: ~a]~a"
                                 (json-object-field entry "id")
                                 (json-object-field entry "reason")
                                 at))))))))

(defparameter +list-agents-config-schema+
  (schemastery:schema-object
   (list :tool-name
         (schemastery:schema-default (schemastery:schema-string) +list-agents-tool-name+)))
  "A deployment's name for the discovery tool; the default is the original's.")

(defun resolve-list-agents-tool-name (config)
  "CONFIG's tool name, validated and defaulted, as a plist."
  (list :tool-name (getf (schemastery:schema-validate +list-agents-config-schema+
                                                      (or config '()))
                         :tool-name)))

(define-tool list-agents
    (:name "list_agents"
     :slots ((ctx) (subagents) (agents)))
  ()
  (let ((arguments (tool-argument-raw args))
        (ctx (list-agents-tool-ctx tool)))
    (let* ((parent (%calling-agent exec +list-agents-tool-name+))
           (runtime (list-agents-tool-subagents tool))
           (agents (list-agents-tool-agents tool))
           ;; The registry drains started tool bodies, so the scan observes the
           ;; call's own signal rather than finishing a slow catalog after
           ;; cancellation.
           (signal (execution-signal exec)))
      (if (string= "descendants" (resolve-list-agents-request arguments))
          (%list-agents-entries
           agents
           (subagent-runtime-list-descendants runtime (agent-id parent) signal)
           t)
          (%list-agents-entries
           agents
           (subagent-runtime-list-children runtime (agent-id parent) signal)
           nil)))))

(defun list-agents-tool-definition (ctx subagents agents
                                     &optional (tool-name +list-agents-tool-name+))
  "The `list_agents' definition over CTX's subagent and agent services."
  (let ((child-properties
          (list "kind" (list "type" "string" "required" t "enum" (vector "child"))
                "id" (list "type" "string" "required" t)
                "label" (list "type" "string" "required" t)
                "status" (list "type" "string" "required" t
                               "enum" (vector "running" "idle" "ready"))
                "parent" (list "type" "string")
                "depth" (list "type" "number")))
        (diagnostic-properties
          (list "kind" (list "type" "string" "required" t "enum" (vector "diagnostic"))
                "id" (list "type" "string" "required" t)
                "reason" (list "type" "string" "required" t
                               "enum" (vector "corrupt" "unsupported" "unavailable"))
                "parent" (list "type" "string")
                "depth" (list "type" "number"))))
    (tool-definition-plist
     (make-list-agents-tool
      :ctx ctx
      :subagents subagents
      :agents agents
      :name tool-name
      :description +list-agents-description+
      :parameters
      (list "scope"
            (list "type" "string"
                  "enum" (vector "children" "descendants")
                  "description" (concatenate
                                 'string
                                 "children (default) lists direct children only; descendants walks the "
                                 "complete tree below you.")))
      :output
      (list :schema
            (list "type" "array"
                  "items" (list "oneOf"
                                (vector (list "type" "object"
                                              "additionalProperties" nil
                                              "properties" child-properties)
                                        (list "type" "object"
                                              "additionalProperties" nil
                                              "properties" diagnostic-properties))))
            :render (lambda (arguments entries)
                      (vector (list :type :text
                                    :text (%list-agents-render arguments entries)))))))))


(defun apply-tool-subagent-list-agents (ctx tools subagents agents &optional config)
  "Register the discovery tool on CTX under CONFIG's name.

TOOLS, SUBAGENTS, and AGENTS are the composition's instances; answers the
registration's disposer, which the service's ACTIVATE owns."
  (tool-runtime-register
   tools ctx
   (list-agents-tool-definition
    ctx subagents agents
    (getf (resolve-list-agents-tool-name config) :tool-name))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-subagent-list-agents-service
    (:documentation
     "The `list_agents' discovery tool.

CONTEXT owns the registration, TOOLS is the tool registry, SUBAGENTS the subagent
runtime, AGENTS the live Agent registry that turns a durable row into a status,
and CONFIGURATION the deployment's tool name.  ACTIVATE registers the definition
and keeps its disposer; DEACTIVATE runs it.")
  ((context :initarg :context :reader tool-subagent-list-agents-service-context)
   (tools :initarg :tools :reader tool-subagent-list-agents-service-tools)
   (subagents :initarg :subagents :reader tool-subagent-list-agents-service-subagents)
   (agents :initarg :agents :reader tool-subagent-list-agents-service-agents)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :reader tool-subagent-list-agents-service-configuration)
   (disposers :initform '() :accessor tool-subagent-list-agents-service-disposers)))

(defmethod activate ((service tool-subagent-list-agents-service))
  (unless (and (tool-subagent-list-agents-service-context service)
               (tool-subagent-list-agents-service-tools service)
               (tool-subagent-list-agents-service-subagents service)
               (tool-subagent-list-agents-service-agents service))
    (error "native tool-subagent-list-agents requires :CONTEXT, :TOOLS, :SUBAGENTS, and :AGENTS"))
  (setf (tool-subagent-list-agents-service-disposers service)
        (list (apply-tool-subagent-list-agents
               (tool-subagent-list-agents-service-context service)
               (tool-subagent-list-agents-service-tools service)
               (tool-subagent-list-agents-service-subagents service)
               (tool-subagent-list-agents-service-agents service)
               (tool-subagent-list-agents-service-configuration service))))
  service)

(defmethod deactivate ((service tool-subagent-list-agents-service))
  (dolist (dispose (tool-subagent-list-agents-service-disposers service))
    (funcall dispose))
  (setf (tool-subagent-list-agents-service-disposers service) '())
  (values))
