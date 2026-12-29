;;;; index.lisp --- the globally named `send_message` and `interrupt_agent` tools
;;;;
;;;; Port of `tool-subagent-control/src/index.ts'.
;;;;
;;;; Thin model-facing adapters over the subagent service's send and interrupt
;;;; operations.  They perform no lifecycle routing of their own — residency, cold
;;;; resume, and interrupt authorization belong to the service — and they live
;;;; apart from the provider-bound `tool-subagent' instances so several delegation
;;;; tools share one control API.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The definitions are values, and the plugin registers them
;;;;     `defineTool' builds a definition and `ctx.tools.register' installs it in
;;;;     one expression.  The port keeps the two apart so a test can hold the
;;;;     definition, which is why they are named here; the plugin registers exactly
;;;;     those two.
;;;;
;;;;   `markAdjacentAgentSendMessageTool' marks the definition object
;;;;     The original hangs a symbol-keyed property on the definition.  The port's
;;;;     definitions are JSON objects, so the seam keeps an EQ set of the adjacent
;;;;     messaging tools and answers membership from it; `send_message' is
;;;;     registered through that mark.
;;;;
;;;;   The prose names the sibling by role, not by its default name
;;;;     The original's descriptions say `send_message'.  A deployment may rename the
;;;;     tools (the config below exists for that), so the prose says "a message send"
;;;;     where the name would otherwise go stale.
;;;;
;;;;   The service calls are the seam's own operations
;;;;     `ctx.subagents.sendMessage' and `.interrupt' are `SUBAGENT-RUNTIME-SEND-
;;;;     MESSAGE' and `SUBAGENT-RUNTIME-INTERRUPT'; the authority plist and the
;;;;     message content are the same values, and the answers are the seam's
;;;;     (a durable message id, and acceptance).

(in-package #:eikonal.harness.native.tool-subagent-control)

(alexandria:define-constant +send-message-tool-name+ "send_message"
  :test #'equalp
  :documentation "The model-facing name of the adjacent-agent messaging tool.")

(alexandria:define-constant +interrupt-agent-tool-name+ "interrupt_agent"
  :test #'equalp
  :documentation "The model-facing name of the ancestor-authorized interrupt tool.")

(defparameter +send-message-description+
  (concatenate 'string
               "Send a message to a direct continuable child by its agent id. If you are a resident continuable child, "
               "you may also target your direct parent. If the target is still working, the message steers its nearest step; "
               "if it is idle, the message starts a turn. This call returns no answer from the agent — only confirmation "
               "that the message was delivered. A failure means the message was NOT delivered.")
  "The tool's own description, which also states what a failure means.")

(defparameter +interrupt-agent-description+
  (concatenate 'string
               "Request cancellation of a background agent's current turn by its agent id. The target may be your "
               "direct child or a deeper agent created under you. Only the current turn stops: messages already "
               "queued for the agent stay parked until a later message send, agents it started keep running, and "
               "the agent itself stays available for follow-ups. This call returns as soon as the stop request is "
               "accepted, so the target may keep running briefly; interrupting an agent that already finished is "
               "an accepted no-op.")
  "The tool's own description, which states exactly what stops.")

(defun %calling-agent (exec operation)
  "EXEC's calling agent, refusing OPERATION for a caller that has none.

Ancestor authority and durable sender attribution both need an exact live agent,
so a non-agent caller is refused rather than guessed at."
  (or (execution-agent exec)
      (error "~a requires a calling agent (exec.agent was undefined)" operation)))

(defconfig tool-subagent-control-config
  ((send-message-tool-name
    :type :string :default "send_message"
    :documentation "The name to register the adjacent-agent messaging tool under.")
   (interrupt-agent-tool-name
    :type :string :default "interrupt_agent"
    :documentation "The name to register the ancestor-authorized interrupt tool under.")))

(define-tool send-message
    (:name "send_message"
     :safety :read
     :slots ((ctx) (subagents)))
  ((agent-id string :required t :wire "agent_id"
             :description "The agent id of your direct continuable child, or your direct parent when you are a resident continuable child.")
   (message string :required t
            :description "The message to deliver to the agent."))
  (let* ((arguments (tool-argument-raw args))
         (ctx (send-message-tool-ctx tool))
         (tool-name (eikonal.harness.native.tools:tool-name tool))
         (sender (%calling-agent exec tool-name))
         (message (vector (list :type :text
                                :text (json-object-field arguments "message")))))
    (list "messageId"
          (subagent-runtime-send-message
           (send-message-tool-subagents tool)
           sender
           (json-object-field arguments "agent_id")
           message
           (list :signal (execution-signal exec))))))

(define-tool interrupt-agent
    (:name "interrupt_agent"
     :safety :read
     :slots ((ctx) (subagents)))
  ((agent-id string :required t :wire "agent_id"
             :description "The agent id of the running agent to interrupt."))
  (let* ((arguments (tool-argument-raw args))
         (ctx (interrupt-agent-tool-ctx tool))
         (tool-name (eikonal.harness.native.tools:tool-name tool))
         (caller (%calling-agent exec tool-name)))
    (subagent-runtime-interrupt
     (interrupt-agent-tool-subagents tool)
     (json-object-field arguments "agent_id")
     (list :kind :ancestor :agent caller))
    (list "accepted" t)))

(defun send-message-tool-definition (ctx subagents
                                    &optional (tool-name +send-message-tool-name+))
  "The `send_message' definition over CTX's subagent service.

Registered through the seam's adjacent-messaging mark, which is how the
continuation manager recognizes the standard tool."
  (mark-adjacent-agent-send-message-tool
   (tool-definition-plist
    (make-send-message-tool
     :ctx ctx
     :subagents subagents
     :name tool-name
     :description +send-message-description+
     :parameters (list "agent_id"
                       (list "type" "string" "required" t
                             "description" (concatenate
                                            'string
                                            "The agent id of your direct continuable child, or your direct "
                                            "parent when you are a resident continuable child."))
                       "message"
                       (list "type" "string" "required" t
                             "description" "The message to deliver to the agent."))
     :output (list :schema (list "type" "object"
                                 "additionalProperties" nil
                                 "properties" (list "messageId"
                                                    (list "type" "string" "required" t)))
                   :render (lambda (arguments value)
                             (declare (ignore value))
                             (vector (list :type :text
                                           :text (format nil "message delivered to agent ~a"
                                                         (json-object-field arguments "agent_id"))))))))))

(defun interrupt-agent-tool-definition (ctx subagents
                                       &optional (tool-name +interrupt-agent-tool-name+))
  "The `interrupt_agent' definition over CTX's subagent service.

The service authorizes the exact live caller against the target's recorded
lineage; this tool adds no authority of its own."
  (tool-definition-plist
   (make-interrupt-agent-tool
    :ctx ctx
    :subagents subagents
    :name tool-name
    :description +interrupt-agent-description+
    :parameters (list "agent_id"
                      (list "type" "string" "required" t
                            "description" "The agent id of the running agent to interrupt."))
    :output (list :schema (list "type" "object"
                                "additionalProperties" nil
                                "properties" (list "accepted"
                                                   (list "type" "boolean" "required" t)))
                  :render (lambda (arguments value)
                            (declare (ignore value))
                            (vector (list :type :text
                                          :text (format nil "interrupt requested for agent ~a"
                                                        (json-object-field arguments "agent_id")))))))))

(defun apply-tool-subagent-control (ctx tools subagents &optional config)
  "Register the control tools on CTX under CONFIG's names.

TOOLS and SUBAGENTS are the composition's instances; answers the two
registrations' disposers, which the service's ACTIVATE owns.  CONFIG is the
validated TOOL-SUBAGENT-CONTROL-CONFIG, or NIL for the default names."
  (let* ((config (or config (make-tool-subagent-control-config '()))))
    (list (tool-runtime-register
           tools ctx
           (send-message-tool-definition
            ctx subagents
            (tool-subagent-control-config-send-message-tool-name config)))
          (tool-runtime-register
           tools ctx
           (interrupt-agent-tool-definition
            ctx subagents
            (tool-subagent-control-config-interrupt-agent-tool-name config))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-subagent-control-service
    (:mixins disposable-service-mixin
     :documentation
     "The globally named `send_message' and `interrupt_agent' control tools.

CONTEXT is the registration context the tools register on, TOOLS the tool
registry, SUBAGENTS the subagent runtime, and CONFIGURATION the deployment's tool
names as a validated TOOL-SUBAGENT-CONTROL-CONFIG.  ACTIVATE registers both
definitions and keeps their disposers; DEACTIVATE runs them in reverse.")
  ((context :initarg :context :reader tool-subagent-control-service-context)
   (tools :initarg :tools :reader tool-subagent-control-service-tools)
   (subagents :initarg :subagents :reader tool-subagent-control-service-subagents)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :reader tool-subagent-control-service-configuration)))

(defmethod activate ((service tool-subagent-control-service))
  (unless (and (tool-subagent-control-service-context service)
               (tool-subagent-control-service-tools service)
               (tool-subagent-control-service-subagents service))
    (error "native tool-subagent-control requires :CONTEXT, :TOOLS, and :SUBAGENTS"))
  (service-add-disposers
   service
   (apply-tool-subagent-control
    (tool-subagent-control-service-context service)
    (tool-subagent-control-service-tools service)
    (tool-subagent-control-service-subagents service)
    (tool-subagent-control-service-configuration service)))
  service)
