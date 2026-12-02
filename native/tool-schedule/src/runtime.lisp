;;;; runtime.lisp --- the refusal surface and shared guidance every Schedule tool uses
;;;;
;;;; Port of the shared half of `packages/schedule/tool-schedule/src/index.ts':
;;;; the refusal shape, the delegated-caller refusal, the caller requirement, and
;;;; the `tool:schedule' authorization section.
;;;;
;;;; Differences from the original:
;;;;   The section is registered against the prompt registry instance
;;;;     `REGISTER-SCHEDULE-GUIDANCE' takes the registry the composition supplies,
;;;;     so a context without one simply gets the tools and no section; nothing
;;;;     probes a package or a context for a service.
;;;;   Delegation depth is the Session header's own fact
;;;;     The original reads `delegationDepthOf(agent)'.  The native Session header
;;;;     persists `:DELEGATION-DEPTH', so the refusal reads it directly instead of
;;;;     probing the legacy subagent package — one spelling of the fact, and no
;;;;     dependency on a system another migration owns.

(in-package #:eikonal.harness.native.tool-schedule)

(define-condition schedule-tool-refusal (error)
  ((code :initarg :code :reader schedule-tool-refusal-code)
   (message :initarg :message :reader schedule-tool-refusal-message))
  (:report (lambda (condition stream)
             (write-string (schedule-tool-refusal-message condition) stream))))

(defun %delegation-depth (agent)
  "AGENT's delegation depth, or 0 when AGENT is NIL or its header states none."
  (let ((session (and agent (agent-session agent))))
    (or (and session (session-header-delegation-depth (session-header session)))
        0)))

(defun %session-id (agent)
  "AGENT's session id, or NIL."
  (let ((session (and agent (agent-session agent))))
    (and session (session-id session))))

(defun %refuse-code (code message)
  (error 'schedule-tool-refusal :code code :message message))

(defun %execute (agent thunk)
  "THUNK's answer for AGENT, refusing an absent or delegated caller first."
  (unless agent
    (%refuse-code :invalid-rule "the scheduled-task tools need a calling agent"))
  (let ((depth (%delegation-depth agent)))
    (when (plusp depth)
      (%refuse-code :subagent-session
                    "A delegated subagent cannot use scheduled tasks.")))
  (funcall thunk))

(defun %output (value)
  "VALUE as the tool result the output schema declares."
  (vector (list :type :text
                :text (eikonal.harness.util.json:json-stringify value))))

(alexandria:define-constant +output-schema+ (list "type" "object" "additionalProperties" t)
  :test #'equalp
  :documentation "The output schema every Schedule tool declares: an opaque JSON object.")

(alexandria:define-constant +management-authorization+ "Only create or modify scheduled tasks at the user's explicit request; prior explicit user authorization for the running scheduled task remains valid."
  :test #'equalp
  :documentation "The shared authorization instruction the `tool:schedule' section carries.")

(alexandria:define-constant +schedule-section-name+ "tool:schedule"
  :test #'equalp
  :documentation "The prompt section that names when a task may be created or changed.")

(defun register-schedule-guidance (context prompts)
  "Register the `tool:schedule' section on PROMPTS in CONTEXT.

The text is the shared authorization instruction.  Answers the registration's
disposer, or NIL when the composition supplies no prompt registry."
  (when prompts
    (system-prompt-section prompts context
                           (list :name +schedule-section-name+
                                 :order (system-prompt-get-section-order
                                         prompts :tool-schedule)
                                 :text (lambda (assemble-context)
                                         (declare (ignore assemble-context))
                                         +management-authorization+)))))
