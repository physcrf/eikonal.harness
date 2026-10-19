;;;; host-session.lisp --- the `$` ops served from the agent and the process
;;;;
;;;; Port of the `session.*' and `env.*' ops of `createHostOps' in
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts'.  They are the ones
;;;; that need no composed capability beyond the calling agent and this process's
;;;; environment; the ops that do (fs, http, process, store, command, tool, ui)
;;;; remain, listed in the .asd's long description.
;;;;
;;;; Differences from the original:
;;;;   An op table is a function
;;;;     `createHostOps' answers an `OpTable' record; HOST-OPS answers a function
;;;;     from an op name to its handler, which is the shape `engine-invoke' (and so
;;;;     `op-core') already takes.
;;;;   `session.turns' reads the log
;;;;     The original reads the `turnBoundary' projection; this port counts the
;;;;     session's `turn/start' events, which is the same fact without a projection
;;;;     registry this module does not carry.
;;;;   `session.usage' reports the creation time and an empty context
;;;;     The original folds the `contextPressure' projection.  That projection is
;;;;     not part of this module's seam, so the usage answers the header's
;;;;     creation time with a zero window rather than inventing a pressure.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +mods-api-version+
  (list "version" "claude-code-mods/0.1" "engine" "deepseek-harness")
  "The `$.session.version()' answer.")

(defun %session-agent (context op)
  "CONTEXT's binding agent, or the refusal naming OP."
  (let ((agent (getf (getf context :binding) :agent)))
    (unless agent
      (error "$.~a needs a live agent, and this event has none" op))
    agent))

(defun %session-turns (agent)
  (loop for event across (session-events (agent-session agent))
        count (eq (event-type event) :turn/start)))

(defun host-session-ops (aliases)
  "The `session.*' and `env.*' handlers, as a function of the op name.

ALIASES is the tool-name alias table `$.session.messages' projects tool names
through.  Answers a handler or NIL for an op this table does not serve."
  (lambda (op)
    (cond
      ((equal op "session.id")
       (lambda (input context)
         (declare (ignore input))
         (agent-id (%session-agent context "session.id"))))
      ((equal op "session.cwd")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (%session-agent context "session.cwd")))
           (session-header-cwd (session-header (agent-session agent))))))
      ((equal op "session.root")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (%session-agent context "session.root")))
           (or (session-header-cwd (session-header (agent-session agent)))
               (uiop:getcwd)))))
      ((equal op "session.model")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (%session-agent context "session.model")))
           (or (getf (agent-options agent) :model) ""))))
      ((equal op "session.turns")
       (lambda (input context)
         (declare (ignore input))
         (%session-turns (%session-agent context "session.turns"))))
      ((equal op "session.messages")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (%session-agent context "session.messages")))
           (session-messages (coerce (session-derive-messages (agent-session agent)) 'list)
                             aliases))))
      ((equal op "session.usage")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (%session-agent context "session.usage")))
           (list "startedAt" (session-header-created-at (session-header (agent-session agent)))
                 "context" (list "window" 0)
                 "rateLimits" (vector)))))
      ((equal op "session.version")
       (lambda (input context)
         (declare (ignore input context))
         +mods-api-version+))
      ((equal op "env.get")
       (lambda (input context)
         (declare (ignore context))
         (let ((name (json-object-field input "name")))
           (unless (and name (stringp name))
             (error "$.env.get name must be a string"))
           (uiop:getenv name))))
      ((equal op "env.set")
       (lambda (input context)
         (declare (ignore context))
         (let ((name (json-object-field input "name"))
               (value (json-object-field input "value")))
           (unless (and name (stringp name))
             (error "$.env.set name must be a string"))
           (sb-posix:setenv name (or value "") 1)
           nil)))
      (t nil))))
