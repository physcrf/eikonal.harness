;;;; tool-ask-user.lisp --- the schema, the projection, and the failure pass-through
;;;;
;;;; Port of tests/tool-ask-user.spec.ts, with the differences below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The structured failure's `name' is the condition class
;;;;     Upstream asserts `error.info.name === 'UserQuestionError''.  The port
;;;;     derives that member from the condition class — see EIKONAL.HARNESS.NATIVE.TOOLS's
;;;;     %ERROR-INFO — so the value is the lowercased class name,
;;;;     `"user-question-error"'.  The cases assert that spelling.
;;;;
;;;;   The ordered JSON text is asserted byte for byte
;;;;     The original compares the rendered content with `toEqual'; the port keeps
;;;;     the same literal, because the value's key order (`id', `selected',
;;;;     `custom') is part of the declared contract the renderer must preserve.
;;;;
;;;;   The stubs are real agents, and enter the registry
;;;;     See suite.lisp: `ctx.agents.enter(root, undefined)' is the registry's
;;;;     AGENT-REGISTRY-ENTER, and an unregistered stub stands in for the
;;;;     original's interface cast only where the case never reads the registry.
;;;;
;;;;   Codes and structured values compare by content, not identity
;;;;     The original compares a code string and a shape with `toEqual'.  Here the
;;;;     request, the value, and the answer shapes compare with DEEP-EQUAL-JSON —
;;;;     `equal' would keep two vectors apart — while the structured `info' plist
;;;;     compares with EQUAL, whose string comparison is by value.

(in-package #:eikonal.harness.native.tool-ask-user/tests)

(in-suite tool-ask-user-suite)

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(test registers-a-model-facing-tool-schema
  (let* ((ctx (mounted))
         (schema (schema-of ctx "ask_user_question")))
    (is (not (null schema)))
    (is (equal "ask_user_question" (getf schema :name)))
    (let* ((parameters (getf schema :parameters))
           (properties (json-object-field parameters "properties")))
      (is (equal "object" (json-object-field parameters "type")))
      (is (equal '("questions") (coerce (json-object-field parameters "required") 'list)))
      (let* ((questions (json-object-field properties "questions"))
             (items (json-object-field questions "items"))
             (item-properties (json-object-field items "properties"))
             (options (json-object-field item-properties "options"))
             (option-items (json-object-field options "items"))
             (option-properties (json-object-field option-items "properties")))
        (is (equal "array" (json-object-field questions "type")))
        (is (equal "string" (json-object-field (json-object-field item-properties "id") "type")))
        (is (equal "string"
                   (json-object-field (json-object-field item-properties "question") "type")))
        (is (equal "string"
                   (json-object-field (json-object-field item-properties "header") "type")))
        (is (equal "array" (json-object-field options "type")))
        (is (equal "boolean"
                   (json-object-field (json-object-field item-properties "multi_select") "type")))
        (is (equal "string"
                   (json-object-field (json-object-field option-properties "label") "type")))
        (is (equal "string"
                   (json-object-field (json-object-field option-properties "description") "type")))
        (is (not (member "value" (keys-of option-properties) :test #'equal)))
        (is (not (member "recommended" (keys-of option-properties) :test #'equal)))
        (is (not (member "preview" (keys-of option-properties) :test #'equal)))))))

;;; ---------------------------------------------------------------------------
;;; Delegation and projection
;;; ---------------------------------------------------------------------------

(test asks-the-registered-user-questions-provider-and-projects-structured-answers-to-text
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-answerer "pnpm")
      (register-answerer ctx answerer)
      (let ((result (call ctx "ask_user_question"
                          (list "questions"
                                (vector (list "id" "pkg"
                                              "question" "Which package manager should I use?"
                                              "options"
                                              (vector (list "label" "pnpm"
                                                            "description" "Use pnpm workspaces."))))))))
        (is (null (getf result :is-error)))
        (is (equal "{\"answers\":[{\"id\":\"pkg\",\"selected\":[\"pnpm\"]}]}" (text result)))
        (is (eql 1 (length (funcall seen))))
        (is (deep-equal-json
             (vector (list :id "pkg"
                           :question "Which package manager should I use?"
                           :options (vector (list :label "pnpm"
                                                  :description "Use pnpm workspaces."))))
             (getf (first (funcall seen)) :questions)))))))

(test passes-recommended-option-labels-through-without-adding-schema-fields
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-answerer "pnpm (Recommended)")
      (register-answerer ctx answerer)
      (call ctx "ask_user_question"
            (list "questions"
                  (vector (list "id" "pkg"
                                "question" "Which package manager should I use?"
                                "options"
                                (vector (list "label" "pnpm (Recommended)")
                                        (list "label" "npm"))))))
      (is (deep-equal-json
           (vector (list :label "pnpm (Recommended)") (list :label "npm"))
           (getf (aref (getf (first (funcall seen)) :questions) 0) :options))))))

(test projects-custom-answers-and-multi-select-choices
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen)
        (record-answerer
         (lambda (request)
           (declare (ignore request))
           (list :answers
                 (vector (list :id "targets" :selected (vector "tests" "docs")
                               :custom "release notes")
                         (list :id "labels-only" :selected (vector "tests"))
                         (list :id "notes" :selected #() :custom "ship today")))))
      (declare (ignore seen))
      (register-answerer ctx answerer)
      (let ((result (call ctx "ask_user_question"
                          (list "questions"
                                (vector (list "id" "targets"
                                              "question" "What should I update?"
                                              "options" (vector (list "label" "tests")
                                                                (list "label" "docs"))
                                              "multi_select" t)
                                        (list "id" "labels-only"
                                              "question" "Which labels should I keep?"
                                              "options" (vector (list "label" "tests")
                                                                (list "label" "docs"))
                                              "multi_select" t)
                                        (list "id" "notes" "question" "Any note?"))))))
        (is (null (getf result :is-error)))
        (is (deep-equal-json
             (list "answers"
                   (vector (list "id" "targets" "selected" (vector "tests" "docs")
                                 "custom" "release notes")
                           (list "id" "labels-only" "selected" (vector "tests"))
                           (list "id" "notes" "selected" #() "custom" "ship today")))
             (getf result :value)))
        (is (equal (concatenate
                    'string
                    "{\"answers\":[{\"id\":\"targets\",\"selected\":[\"tests\",\"docs\"],"
                    "\"custom\":\"release notes\"},{\"id\":\"labels-only\","
                    "\"selected\":[\"tests\"]},{\"id\":\"notes\",\"selected\":[],"
                    "\"custom\":\"ship today\"}]}")
                   (text result)))))))

;;; ---------------------------------------------------------------------------
;;; Passing the execution through
;;; ---------------------------------------------------------------------------

(test passes-the-tool-abort-signal-to-the-user-questions-request
  (let ((ctx (mounted))
        (controller (make-abort-signal)))
    (multiple-value-bind (answerer seen) (make-answerer "ok")
      (register-answerer ctx answerer)
      (call ctx "ask_user_question"
            (list "questions" (vector (list "id" "continue" "question" "Continue?")))
            :signal controller)
      (is (eq controller (getf (first (funcall seen)) :signal))))))

(test passes-optional-header-and-a-resumed-runtime-root-through-to-the-request
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-answerer "ok")
      (register-answerer ctx answerer)
      (let ((agent (stub-agent "resumed-root")))
        (agent-registry-enter (agents-of ctx) agent nil)
        (let ((result (call ctx "ask_user_question"
                            (list "questions"
                                  (vector (list "id" "continue"
                                                "header" "Confirm"
                                                "question" "Continue?")))
                            :agent agent)))
          (is (equal "{\"answers\":[{\"id\":\"continue\",\"selected\":[\"ok\"]}]}"
                     (text result)))
          (let ((request (first (funcall seen))))
            (is (equal "Confirm" (getf (aref (getf request :questions) 0) :header)))
            (is (eq agent (getf request :agent)))))))))

;;; ---------------------------------------------------------------------------
;;; Failure pass-through
;;; ---------------------------------------------------------------------------

(test returns-structured-user-questions-errors-through-tool-execution
  (let ((ctx (mounted)))
    (let ((result (call ctx "ask_user_question"
                        (list "questions" (vector (list "id" "continue"
                                                        "question" "Continue?"))))))
      (is (eq t (getf result :is-error)))
      (is (equal (list :name "user-question-error" :code "NO_PROVIDER")
                 (getf (getf result :error) :info))))))

(test rejects-a-live-runtime-owned-agent-with-a-structured-delegated-caller-error
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-answerer "ok")
      (register-answerer ctx answerer)
      (let* ((registry (agents-of ctx))
             (root (stub-agent "root"))
             (child (stub-agent "child")))
        (agent-registry-enter registry root nil)
        (agent-registry-enter registry child root)
        (let ((result (call ctx "ask_user_question"
                            (list "questions" (vector (list "id" "continue"
                                                            "question" "Continue?")))
                            :agent child)))
          (is (eq t (getf result :is-error)))
          (is (equal (list :name "user-question-error" :code "DELEGATED_CALLER")
                     (getf (getf result :error) :info)))
          (is (equal (concatenate
                      'string
                      "Error: human interaction is unavailable while the calling agent is owned by another live agent; "
                      "include the unresolved question or decision in the child agent's final result")
                     (text result)))
          (is (eql 0 (length (funcall seen)))))))))

(test returns-a-structured-error-for-empty-question-batches
  (let ((ctx (mounted)))
    (let ((result (call ctx "ask_user_question" (list "questions" #()))))
      (is (eq t (getf result :is-error)))
      (is (equal (list :name "user-question-error" :code "EMPTY_QUESTIONS")
                 (getf (getf result :error) :info))))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(test unregisters-the-tool-when-its-plugin-fiber-is-disposed
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-user-questions ctx)
    (let ((fiber (mount-ask-user ctx)))
      (is (not (null (tool-runtime-get (registry-of ctx) "ask_user_question"))))
      (cordis:fiber-dispose fiber)
      (is (null (tool-runtime-get (registry-of ctx) "ask_user_question"))))))
;;; ---------------------------------------------------------------------------
;;; The timed definition
;;; ---------------------------------------------------------------------------

(test the-timed-timeout-is-minus-one-or-one-to-two-million-seconds
  (is (eql -1 (validate-timed-timeout -1)))
  (is (eql 120 (validate-timed-timeout 120)))
  (is (eql 2147483 (validate-timed-timeout 2147483)))
  (dolist (bad (list 0 -2 2147484 1.5 "10" nil))
    (signals error (validate-timed-timeout bad))))

(test the-timed-id-check-refuses-a-repeated-question
  (is (null (validate-question-ids
             (list (list :id "a") (list :id "b")))))
  (signals error
    (validate-question-ids (list (list :id "a") (list :id "a")))))

(test the-timed-parameters-carry-the-timeout-marker
  (let ((parameters (timed-parameters-spec)))
    ;; A three-element `is' is read as (is test expected actual), so read the
    ;; marker into a binding first.
    (let ((marker (getf parameters +timed-wait-parameter+)))
      (is (not (null marker)))
      (is (equal "integer" (json-object-field marker "type"))))
    (is (equal "array" (json-object-field (json-object-field parameters "questions") "type")))
    ;; The nested objects state their openness explicitly, as every compiled
    ;; schema in this port must.
    (let ((items (json-object-field (json-object-field parameters "questions") "items")))
      (is (eq t (json-object-field items "additionalProperties"))))))

(test the-timed-output-offers-exactly-pending-or-answers
  (let* ((schema (timed-output-schema-spec))
         (branches (json-object-field schema "oneOf")))
    (is (= 2 (length branches)))
    ;; The author DSL marks each required member inside its own property map.
    (let ((properties (json-object-field (aref branches 0) "properties")))
      (dolist (name '("pending" "callId" "message"))
        (is (eq t (json-object-field (json-object-field properties name) "required")))))
    (let ((properties (json-object-field (aref branches 1) "properties")))
      (is (eq t (json-object-field (json-object-field properties "answers") "required"))))
    ;; Both branches are closed objects: `additionalProperties' is stated false.
    (is (not (json-object-field (aref branches 0) "additionalProperties")))))

(test the-pending-notice-says-what-it-is-and-is-not
  (is (search "pending, not a skipped answer" +pending-notice+))
  (is (search "Do not treat this as permission." +pending-notice+))
  (is (search "answer_to_pending_question" +pending-notice+)))

(test only-a-parameter-carrying-the-timeout-marks-a-timed-schema
  (is (not (null (is-timed-ask-user-question-schema
                  (list :name "ask_user_question"
                        :parameters (list "properties"
                                          (list +timed-wait-parameter+ (list "type" "integer"))))))))
  ;; The legacy schema has no `timeout' member.
  (is (null (is-timed-ask-user-question-schema
             (list :name "ask_user_question"
                   :parameters (list "properties" (list "questions" (list "type" "array")))))))
  ;; Another tool named with a timeout is not this one.
  (is (null (is-timed-ask-user-question-schema
             (list :name "other"
                   :parameters (list "properties"
                                     (list +timed-wait-parameter+ (list "type" "integer"))))))))
