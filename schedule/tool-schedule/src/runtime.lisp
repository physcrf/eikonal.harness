;;;; runtime.lisp --- the refusal surface and shared guidance every Schedule tool uses
;;;;
;;;; Port of the shared half of `packages/schedule/tool-schedule/src/index.ts':
;;;; the refusal shape, the delegated-caller refusal, the caller requirement, and
;;;; the `tool:schedule' authorization section.
;;;;
;;;; Differences from the original:
;;;;   The section is registered by name
;;;;     The system-prompt service is looked up by name, so this system does not
;;;;     depend on it: a context without one gets the tools and no section.

(in-package #:eikonal.harness.schedule.tool-schedule)

(define-condition schedule-tool-refusal (error)
  ((code :initarg :code :reader schedule-tool-refusal-code)
   (message :initarg :message :reader schedule-tool-refusal-message))
  (:report (lambda (condition stream)
             (write-string (schedule-tool-refusal-message condition) stream))))

(defun %delegation-depth (agent)
  "AGENT's delegation depth, or 0 when AGENT is NIL or the reader is unavailable."
  (let* ((package (find-package "EIKONAL.HARNESS.SUBAGENT.SUBAGENT"))
         (reader (and package (find-symbol "DELEGATION-DEPTH-OF" package))))
    (if (and agent reader (fboundp reader))
        (or (funcall reader agent) 0)
        0)))

(defun %session-id (agent)
  "AGENT's session id, or NIL."
  (let ((session (and agent (eikonal.harness.native.agent:agent-session agent))))
    (and session (eikonal.harness.native.session:session-id session))))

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

(defun register-schedule-guidance (ctx)
  "Register the `tool:schedule' section on CTX when a system-prompt service exists.

The text is the shared authorization instruction."
  (let* ((package (find-package "EIKONAL.HARNESS.NATIVE.SYSTEM-PROMPT"))
         (section (and package (find-symbol "SYSTEM-PROMPT-SECTION" package)))
         (order-of (and package (find-symbol "SYSTEM-PROMPT-GET-SECTION-ORDER" package)))
         (service-name (and package (find-symbol "+SYSTEM-PROMPT-SERVICE-NAME+" package)))
         (cordis (find-package "CORDIS"))
         (context-get (and cordis (find-symbol "CONTEXT-GET" cordis))))
    (when (and section order-of service-name context-get)
      (let ((prompts (funcall context-get ctx (symbol-value service-name))))
        (when prompts
          (funcall section prompts ctx
                   (list :name +schedule-section-name+
                         :order (funcall order-of prompts :tool-schedule)
                         :text (lambda (context)
                                 (declare (ignore context))
                                 +management-authorization+)))
          t)))))
