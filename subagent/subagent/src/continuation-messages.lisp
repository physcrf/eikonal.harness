;;;; continuation-messages.lisp --- messages owned by continuable orchestration
;;;;
;;;; Port of `packages/subagent/subagent/src/continuation-messages.ts'.  The
;;;; model-visible messages the continuation manager delivers between adjacent
;;;; Agents: the child's task guidance, one Agent's message to another, and the
;;;; runtime's own account of a settled child.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A message source is a plist
;;;;     `AgentMessageSource' and `SubagentSettledMessageSource' are declaration-
;;;;     merged `MessageSourceMap' members upstream; here each is the plist
;;;;     EIKONAL.HARNESS.LLM.LLM already reads a source with — `:KIND' `:FORM' and the
;;;;     members below — which is what `eikonal.harness.session.session-format-v2-to-v3'
;;;;     validates at the durable boundary.
;;;;   A content block is a plist
;;;;     `{ type: 'text', text }' is `(:TYPE :TEXT :TEXT "…")', the shape
;;;;     EIKONAL.HARNESS.LLM.LLM's CONTENT-BLOCK-TYPE and CONTENT-BLOCK-TEXT read.
;;;;   `sender.id' is the agent id, not the session id
;;;;     `sender.id' is the shared agent and session identity, so both the
;;;;     attribution and the guidance name `AGENT-ID'.
;;;;   The summary switch is a CASE
;;;;     `switch (stopReason)' with an unreachable default (the vocabulary is
;;;;     merge-extensible) becomes a CASE, whose T arm reports an unnameable
;;;;     ending rather than silently as success.

(in-package #:eikonal.harness.subagent.subagent)

(defconstant +agent-message-source-kind+ :agent-message
  "The source kind of a message one Agent addressed to another.")

(defconstant +subagent-settled-message-source-kind+ :subagent-settled
  "The source kind of the runtime's own account of a settled child.

Deliberately a different kind from an Agent message: an Agent message is content
the sender chose, while this message is the manager stating what became of the
child, and a transcript that merged them would credit the child with words it
never wrote.")

(defun make-agent-message-source (sender)
  "Build durable attribution for one adjacent-Agent message from SENDER.

A message another agent addressed to this one, in the `relay' context form, whose
sender session id is SENDER's own identity."
  (list :kind +agent-message-source-kind+
        :form :relay
        :sender-session-id (agent-id sender)))

(defun agent-message-source-sender (source)
  "The session id of the Agent whose tool call produced SOURCE."
  (getf source :sender-session-id))

(defun create-agent-message (sender content)
  "Build the model-visible and durable representation of one Agent's message.

SENDER is the exact live Agent that authored the message and CONTENT the
model-visible blocks it supplied.  Answers the durable user-message
representation delivered to the recipient."
  (create-user-message
   (concatenate 'vector
                (vector (list :type :text :text (format nil "Agent ~a sent a message: "
                                                        (agent-id sender))))
                content)
   (make-agent-message-source sender)))

(defun with-continuable-return-guidance (parent-id prompt)
  "Append adjacent-Agent return guidance to a continuable child's initial task.

PARENT-ID is the durable parent session id named in the guidance and PROMPT the
initial model-visible task blocks.  Answers the task blocks followed by the
continuable return guidance."
  (let ((encoded (json-stringify parent-id))
        ;; The original concatenates adjacent literals; a backslash-newline
        ;; inside a Common Lisp string would keep the newline and the
        ;; continuation's leading whitespace, so the template is joined here.
        (template (concatenate
                   'string
                   "Your parent agent id is ~a. Before you finish, send your result to that agent with "
                   "send_message({ agent_id: ~a, message: \"<self-contained result>\" }). The parent shares "
                   "your workspace but does not automatically receive your transcript, tool output, or reasoning. Send "
                   "earlier messages as well when a finding changes what the parent should do next; sending a message "
                   "does not end your turn.")))
    (concatenate
     'vector prompt
     (vector
      (list :type :text :text (format nil template encoded encoded))))))

(defun settlement-summary (child-id stop-reason)
  "One line telling a parent that a background child is finished, and why.

CHILD-ID is the durable child the parent knows by id and STOP-REASON how the
child's last ordinary turn ended.  The vocabulary is merge-extensible, so an
unnameable ending is reported as unfinished rather than silently as success."
  (let ((subject (format nil "Background subagent ~a" child-id)))
    (case stop-reason
      (:completed
       (format nil "~a finished and will do no further work unless you send it more." subject))
      (:aborted
       (format nil "~a was stopped before it finished." subject))
      (:max-tokens
       (format nil "~a ran out of room before it finished." subject))
      ;; A pre-step rejection — a hook deny, a policy plugin — discarded input
      ;; the child had claimed, so the parent must not treat the task as done.
      (:refusal
       (format nil "~a declined the task." subject))
      (:error
       (format nil "~a failed before it finished." subject))
      (t
       (format nil "~a ended abnormally (~a) before it finished."
               subject (%stop-reason-text stop-reason))))))

(defun create-settlement-message (child-id terminal)
  "Build the runtime-owned settlement notice for one settled Activation.

CHILD-ID is the durable child session id named in the notice and TERMINAL the
recorded terminal state, a plist carrying `:STOP-REASON' and, when the child left
one, `:OUTPUT'.  Answers the durable user-message representation a parent
provider receives."
  (let* ((summary (settlement-summary child-id (getf terminal :stop-reason)))
         ;; Parent providers receive this notice as a user message and may reject
         ;; nontext assistant blocks.  Keep this conversion local so SDK/UI
         ;; consumers retain the complete child output.
         (closing (loop for block across (or (getf terminal :output) (vector))
                        when (and (eq :text (content-block-type block))
                                  (plusp (length (content-block-text block))))
                          collect block))
         (tail (if (null closing)
                   (vector (list :type :text :text "It left no closing message."))
                   (concatenate 'vector
                                (vector (list :type :text :text "Its closing message:"))
                                (coerce closing 'vector)))))
    (create-user-message
     (concatenate 'vector (vector (list :type :text :text summary)) tail)
     (list :kind +subagent-settled-message-source-kind+
           :form :notice
           :summary (bound-context-summary summary)
           :sender-session-id child-id))))
