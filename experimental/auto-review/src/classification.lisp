;;;; classification.lisp --- the source roles the reviewer prompt names
;;;;
;;;; Port of the message-source classification in
;;;; `packages/experimental/auto-review/src/index.ts': which retained text is a
;;;; user instruction, a direct-parent instruction, a checkpoint, or a fact.
;;;;
;;;; The roles are the words the fixed policy prints, so they stay strings.

(in-package #:eikonal.harness.experimental.auto-review)

(defun browser-prompt-p (source)
  "Whether browser admission distinguishes a user prompt from a child's creation
prompt: a `:user' source that carries an `:rpc-id'."
  (and (eq (getf source :kind) :user)
       (stringp (getf source :rpc-id))))

(defun project-instruction-p (source)
  "Whether SOURCE is the current project-instruction source."
  (eq (getf source :kind) :agent-instructions))

(defun checkpoint-p (source)
  "Whether SOURCE is a compaction checkpoint."
  (eq (getf source :kind) :compact-checkpoint))

(defun direct-parent-instruction-p (source parent-session)
  "Whether SOURCE was durably attributed to the child's direct parent."
  (and parent-session
       (eq (getf source :kind) :agent-message)
       (equal (getf source :sender-session-id) parent-session)))

(defstruct (review-creation-prompts (:constructor %make-review-creation-prompts))
  "The model-authored creation prompts of the current and inherited Sessions.

OWN is the seq of the child's own creation prompt, or NIL; ALL is a set of every
creation-prompt seq.  The pair is what keeps a child's unverified creation prompt
from acquiring user authority."
  (own nil)
  (all (make-hash-table :test #'eql)))

(defun creation-prompts (agent events)
  "Identify the model-authored creation prompts in AGENT's Session history.

EVENTS are the reviewed history's session events, oldest first.  A creation prompt
is a `:user' message that follows a `:subagent/descriptor' without browser
admission; the child's own prompt is the one owned by a subagent-origin Session
that names a parent."
  (let* ((session (agent-session agent))
         (prompts (%make-review-creation-prompts))
         (passed-boundary nil))
    (dolist (event events prompts)
      (cond
        ((eq (event-type event) :subagent/descriptor)
         (setf passed-boundary t))
        ((and passed-boundary
              (eq (event-type event) :user/message)
              (let ((source (message-source (user-message-event-message event))))
                (and (eq (getf source :kind) :user)
                     (not (browser-prompt-p source)))))
         (setf (gethash (event-seq event) (review-creation-prompts-all prompts)) t)
         (when (and (session-is-own-seq session (event-seq event))
                    (eq (session-header-origin (session-header session)) :subagent)
                    (session-header-parent-session (session-header session)))
           (return-from creation-prompts
             (progn
               (setf (review-creation-prompts-own prompts) (event-seq event))
               prompts)))
         (setf passed-boundary nil))))))

(defun text-role (source seq prompts session)
  "Assign one retained text block its instruction, constraint, summary, or fact role.

Answers one of `\"user-instruction\"', `\"direct-parent-instruction\"',
`\"checkpoint\"', or `\"fact\"', as the fixed policy spells them."
  (let ((own (review-creation-prompts-own prompts))
        (all (review-creation-prompts-all prompts))
        (parent (session-header-parent-session (session-header session)))
        (origin (session-header-origin (session-header session))))
    (cond ((or (eql seq own)
               (direct-parent-instruction-p source parent))
           "direct-parent-instruction")
          ((gethash seq all) "fact")
          ((eq (getf source :kind) :user)
           ;; A child's unverified creation prompt must not acquire user-level
           ;; authority.
           (if (and (null own) (eq origin :subagent) parent
                    (session-is-own-seq session seq)
                    (not (browser-prompt-p source)))
               "fact"
               "user-instruction"))
          ((checkpoint-p source) "checkpoint")
          (t "fact"))))

(defun filtered-user-entries (seq source content prompts session)
  "Partition one visible user-role message into role-labelled retained blocks."
  (coerce
   (loop for block across (or content #())
         for type = (or (getf block :type) (json-object-field block "type"))
         collect (list "kind" "user-message"
                       "role" (if (and type
                                       (equal (string-downcase (string type)) "text"))
                                  (text-role source seq prompts session)
                                  "fact")
                       "source" source
                       "content" (vector block)))
   'vector))

