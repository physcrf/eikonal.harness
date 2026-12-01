;;;; sources.lisp --- declared message traversal and released V3 source conversion
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/sources.ts.
;;;;
;;;; Two responsibilities: MAP-EVENT-MESSAGES visits only the messages a
;;;; first-party event payload declares, preserving the event's identity when a
;;;; transform returns its input; REWRITE-V3-MESSAGE-SOURCE lifts one released V3
;;;; `plugin' wrapper into the producer-owned kind V4 records, keeping every other
;;;; direct kind and its metadata untouched.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords and kinds are keywords
;;;;     `event.type' is GETF :TYPE and a source's `kind' is :PLUGIN/:USER/:MODEL
;;;;     here.  The conversion therefore answers keyword kinds — the vocabulary
;;;;     the rest of this port stores — while the wire strings appear only in
;;;;     diagnostics.
;;;;   The rename tables are alists and lists of strings
;;;;     `RENAMED_PRODUCERS' keys are the released plugin strings and its values
;;;;     the current kind keywords; `RELEASED_SAME_NAME_PRODUCERS' is a string
;;;;     list, because its members' kinds are their own names interned as
;;;;     keywords.
;;;;   Identity preservation is EQ
;;;;     A transform that answers the same message object, and a mapping whose
;;;;     every element is the same object, answer the original event — the
;;;;     original's `===' comparisons.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

;;; ---------------------------------------------------------------------------
;;; Producer kinds
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +renamed-producers+ '(("compact" . :compact-checkpoint)
    ("tools-code-mode" . :ptc-mode)
    ("tools-ptc" . :ptc-mode)
    ("dsh-compaction-basic" . :compact-basic)
    ("@deepseek-ai/dsh-system-prompt" . :runtime-context))
  :test #'equalp
  :documentation "Released V3 plugin names whose current producer kind is not the plugin string.")

(alexandria:define-constant +released-same-name-producers+ '("agent-instructions" "session-reference" "team-message" "goal"
    "skill-invocation" "skill-catalog" "coordinator" "subagent-report"
    "subagent-settled" "webhook" "agent-message" "model-selection"
    "plan-mode" "time-context" "tmux-context" "user-approval"
    "repeat-tool-reminder" "tool-cordis" "cordis-host-runner" "tool-goal"
    "tool-jobs" "hooks-codex" "hooks-claude-code" "schedule"
    "dsh-session-title-llm")
  :test #'equalp
  :documentation "First-party V3 plugin identities that intentionally keep their current kind.")

(defun %producer-kind (plugin role)
  "The current producer kind for the released V3 PLUGIN string and message ROLE."
  (cond
    ((and (equal plugin "@deepseek-ai/dsh-system-prompt") (eq role :system))
     :system-prompt)
    ((cdr (assoc plugin +renamed-producers+ :test #'equal)))
    ((member plugin +released-same-name-producers+ :test #'equal)
     (intern (string-upcase plugin) :keyword))
    (t (intern (string-upcase (format nil "PLUGIN:~a" plugin)) :keyword))))

;;; ---------------------------------------------------------------------------
;;; Source conversion
;;; ---------------------------------------------------------------------------

(defun rewrite-plugin-source (source seq role)
  "Lift one released V3 `plugin' SOURCE into the producer-owned shape.

SOURCE is a JSON object whose `:KIND' is `:PLUGIN'; SEQ is the event sequence the
diagnostics name and ROLE the enclosing message role, which the one role-sensitive
rename reads.  The answer drops the `:PLUGIN' member and states the producer kind,
retaining every other member."
  (let ((plugin (%field source :plugin)))
    (unless (stringp plugin)
      (error 'session-format-error
             :message (format nil
                              "plugin source at seq ~a is not canonical: plugin requires a string"
                              seq)))
    (let ((kind (%producer-kind plugin role)))
      (if (= 2 (%object-length source))
          (list :kind kind)
          (loop for (key value) on source by #'cddr
                unless (eq key :plugin)
                  append (list key (if (eq key :kind) kind value)))))))

(defun rewrite-v3-message-source (source seq role)
  "Convert released plugin wrappers in SOURCE, retaining every direct kind.

A direct kind (and its metadata) is answered unchanged.  A `:PLUGIN' wrapper is
rewritten by REWRITE-PLUGIN-SOURCE; a missing or empty kind is refused, naming SEQ."
  (let ((kind (%field source :kind)))
    (unless (or (and (keywordp kind) kind)
                (and (stringp kind) (plusp (length kind))))
      (error 'session-format-error
             :message (format nil "message source at seq ~a requires a nonempty kind" seq)))
    (if (or (eq kind :plugin) (equal kind "plugin"))
        (rewrite-plugin-source source seq role)
        source)))

;;; ---------------------------------------------------------------------------
;;; Declared message traversal
;;; ---------------------------------------------------------------------------

(defun %with-data (event data)
  "EVENT with its `:DATA' member replaced by DATA."
  (let ((copy (copy-list event)))
    (setf (getf copy :data) data)
    copy))

(defun %with-field (object key value)
  "OBJECT with KEY set to VALUE, preserving the other members and their order."
  (loop for (member value0) on object by #'cddr
        append (list member (if (eq member key) value value0))))

(defun %message-payload (data type)
  "DATA's `:MESSAGE' member, admitted as one object."
  (let ((message (%field data :message)))
    (unless (is-session-format-json-object message)
      (error 'session-format-error
             :message (format nil "~a requires a message" (%type-text type))))
    message))

(defun %map-messages (array transform type)
  "ARRAY's messages transformed by TRANSFORM.

Signals unless ARRAY is a JSON array of objects.  Answers the transformed vector,
and a second value telling whether every element kept its identity."
  (unless (%array-p array)
    (error 'session-format-error
           :message (format nil "~a requires message array" (%type-text type))))
  (let* ((length (length array))
         (mapped (make-array length))
         (unchanged t))
    (loop for index below length
          for message = (aref array index)
          do (unless (is-session-format-json-object message)
               (error 'session-format-error
                      :message (format nil "~a requires message objects"
                                       (%type-text type))))
             (let ((result (funcall transform message)))
               (setf (aref mapped index) result)
               (unless (eq result message)
                 (setf unchanged nil))))
    (values mapped unchanged)))

(defun %map-array-slot (event data key transform type)
  "EVENT whose DATA's KEY array is transformed, or EVENT when every element held.

A missing or non-array member is refused by %MAP-MESSAGES: the two array-carrying
event types always state their array, and an event that lost it is malformed
rather than merely unchanged."
  (let ((messages (%field data key)))
    (multiple-value-bind (mapped unchanged) (%map-messages messages transform type)
      (if unchanged
          event
          (%with-data event (%with-field data key mapped))))))

(defun map-event-messages (event transform)
  "Visit only the messages EVENT's payload declares, transforming each by TRANSFORM.

A payload that is not an object is answered unchanged.  `user/message' carries its
message as the payload itself; `developer/message', `system/message',
`assistant/message', and `tool/result' carry it under `:MESSAGE';
`agent/inbox/spliced' and `session/title-llm-request' carry arrays under
`:INSERTED' and `:MESSAGES'.  A transform that returns its input leaves the
event's identity intact, element by element for an array."
  (let* ((type (%field event :type))
         (data (%field event :data)))
    (if (not (is-session-format-json-object data))
        event
        (cond
          ((eq type :user/message)
           (let ((mapped (funcall transform data)))
             (if (eq mapped data) event (%with-data event mapped))))
          ((member type '(:developer/message :system/message
                          :assistant/message :tool/result)
                   :test #'eq)
           (let* ((message (%message-payload data type))
                  (mapped (funcall transform message)))
             (if (eq mapped message)
                 event
                 (%with-data event (%with-field data :message mapped)))))
          ((eq type :agent/inbox/spliced)
           (%map-array-slot event data :inserted transform type))
          ((eq type :session/title-llm-request)
           (%map-array-slot event data :messages transform type))
          (t event)))))
