;;;; timed.lisp --- the opt-in timed `ask_user_question' definition
;;;;
;;;; Port of `packages/interaction/tool-ask-user/src/timed.ts' and the two
;;;; projection helpers that recognize a timed call.  The timed tool shares the
;;;; question schema with the legacy one and adds one `timeout' argument: when
;;;; the foreground wait expires before a batch arrives, the call answers a
;;;; `pending' result rather than a skipped answer, and the questions stay
;;;; answerable.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service wait is not ported here
;;;;     `ctx.userQuestions.askTimed' needs a timer and a client that can reject
;;;;     the foreground wait; the port's seam is synchronous.  What is here is
;;;;     everything the tool owns: the timeout validation, the id check, the
;;;;     schema, the pending notice, and the two projections the answering side
;;;;     reads to tell a timed call from a legacy one.
;;;;   The schema is data
;;;;     The original writes the author value-schema inline; here it is one
;;;;     keyword-keyed plist so a test can compare its members without rendering
;;;;     it.

(in-package #:eikonal.harness.interaction.tool-ask-user)

(alexandria:define-constant +timed-wait-parameter+ "timeout"
  :test #'equalp
  :documentation "The parameter whose presence marks the timed `ask_user_question' schema.

The `userQuestions' projection reads this out of the logged request header to
tell a timed call from a legacy one, so the spelling is a wire contract.")

(defparameter +timed-ask-user-description+
  (concatenate 'string
               "Ask brief, direct, self-contained questions about missing information, preferences, or decisions. "
               "Use user-facing terms; assume no knowledge of background work or internal names. "
               "Use distinct stable question IDs. A submitted skipped question is an answer item with empty selected and no custom; "
               "pending instead means no answer batch arrived before the timeout and the user can still answer.")
  "The model-facing description of the timed tool.")

(defparameter +pending-notice+
  (concatenate 'string
               "No answer batch arrived before the timeout. This is pending, not a skipped answer. "
               "Continue useful independent work. The user can still answer; their reply will be a user message "
               "identified as answer_to_pending_question with this callId and the original questions. "
               "Do not treat this as permission.")
  "The `message' a pending result carries.

It is a field of the value rather than prose beside it because the recorded
result text is read back as one JSON object: the projection decides from it that
the call stays answerable, and the client row decides from it that the recorded
result is the timeout rather than an answer batch.")

(defun validate-timed-timeout (timeout)
  "TIME is `-1' or a positive integer of at most 2,147,483 seconds."
  (unless (or (eql timeout -1)
              (and (integerp timeout) (<= 1 timeout 2147483)))
    (error "timeout must be -1 or a positive integer up to 2147483 seconds"))
  timeout)

(defun validate-question-ids (questions)
  "Refuse a batch that repeats one of its own question ids."
  (let ((seen '()))
    (dolist (question questions)
      (let ((id (getf question :id)))
        (when (member id seen :test #'equal)
          (error "question id ~s must be unique within this call" id))
        (push id seen)))
    nil))

(defun timed-parameters-spec ()
  "The timed tool's author parameter schema, as one keyword-keyed plist."
  (list "questions"
        (list "type" "array" "required" t
              "description" "Questions to ask the user."
              "items" (list "type" "object" "additionalProperties" t
                            "properties"
                            (list "id" (list "type" "string" "required" t
                                             "description" "Stable id for this question; echoed in the answer.")
                                  "question" (list "type" "string" "required" t
                                                   "description" "The specific question to ask the user.")
                                  "header" (list "type" "string"
                                                 "description" "Optional short heading for the question, such as \"Confirm\" or \"Choose Mode\".")
                                  "options" (list "type" "array"
                                                  "description" "Optional choices to show the user. If you recommend one, put it first and append \"(Recommended)\" to that label."
                                                  "items" (list "type" "object" "additionalProperties" t
                                                                "properties"
                                                                (list "label" (list "type" "string" "required" t
                                                                                    "description" "Short user-facing option label.")
                                                                      "description" (list "type" "string"
                                                                                          "description" "One sentence explaining the tradeoff or impact."))))
                                  "multi_select" (list "type" "boolean"
                                                       "description" "Whether the user may select more than one option. Defaults to false."))))
        ;; The presence of this member is the marker; its text names the default.
        +timed-wait-parameter+
        (list "type" "integer"
              "description" "Wait seconds for the entire batch (default 120); omit unless the user specifies a duration. Use -1 only when an answer is required before proceeding.")))

(defun timed-output-schema-spec ()
  "The timed tool's closed output schema: a pending result or an answer batch."
  (let ((custom (list "type" "string"
                      "description" "Optional free-form answer; omitted for a skipped question."))
        (selected (list "type" "array" "required" t
                        "items" (list "type" "string")
                        "description" "Selected option labels. Empty with no custom means the user explicitly skipped this question."))
        (answer-id (list "type" "string" "required" t
                         "description" "Stable question id echoed from the request.")))
    (let ((answer-item (list "type" "object" "additionalProperties" nil
                             "properties" (list "id" answer-id
                                                "selected" selected
                                                "custom" custom)))
          (pending (list "type" "boolean" "enum" (vector t) "required" t
                         "description" "True when the foreground wait expired before the user submitted an answer batch. The questions remain answerable; this is not a skipped answer."))
          (call-id (list "type" "string" "required" t
                         "description" "Tool call whose unanswered questions remain pending."))
          (message (list "type" "string" "required" t
                         "description" "How to continue while the questions stay answerable.")))
      (list "oneOf"
            (vector
             (list "type" "object" "additionalProperties" nil
                   "properties" (list "pending" pending
                                      "callId" call-id
                                      "message" message))
             (list "type" "object" "additionalProperties" nil
                   "properties"
                   (list "answers"
                         (list "type" "array" "required" t
                               "description" "Submitted answer batch with one item per question. A skipped question has empty selected and no custom; unlike pending, the user has completed the batch."
                               "items" answer-item))))))))

;;; ---------------------------------------------------------------------------
;;; Recognizing a timed call
;;; ---------------------------------------------------------------------------

(defun is-timed-ask-user-question-schema (tool)
  "Whether TOOL, one logged header schema, is the timed `ask_user_question' tool's.

True only for the `ask_user_question' name with a `timeout' member in its
parameters, which is what the projection switches on.  The tool record is
keyword-keyed; its parameter map is a wire object, so it is read by field name."
  (and (equal "ask_user_question" (getf tool :name))
       (let ((properties (json-object-field (getf tool :parameters) "properties")))
         (and (consp properties)
              (json-object-field properties +timed-wait-parameter+)
              t))))
