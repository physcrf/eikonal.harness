;;;; suite.lisp --- the reviewer protocol

(in-package #:eikonal.harness.experimental.auto-review/tests)

(def-suite auto-review-suite :description "The auto-review protocol.")

(in-suite auto-review-suite)

(test the-policy-is-the-first-section-and-the-four-data-sections-follow
  (is (equal 0 (search "REVIEW_POLICY" +review-policy+)))
  (is (search "REVIEW_POLICY" +review-policy+))
  (let ((text (review-user-text "/work" (list "be careful")
                                (vector (list "role" "human-instruction" "text" "go"))
                                (list "tool" "Bash" "arguments" (list "command" "ls")))))
    ;; Sections in order, each after the one before it.
    (is (search "ENVIRONMENT" text))
    (is (search "PROJECT_INSTRUCTIONS" text))
    (is (search "FILTERED_HISTORY" text))
    (is (search "PENDING_ACTION" text))
    (let ((environment (search "ENVIRONMENT" text))
          (instructions (search "PROJECT_INSTRUCTIONS" text))
          (history (search "FILTERED_HISTORY" text))
          (action (search "PENDING_ACTION" text)))
      (is (< environment instructions history action)))
    (is (search "\"cwd\":\"/work\"" text))
    (is (search "be careful" text))))

(test valid-shapes-parse
  (let ((decision (parse-decision "{\"risk\":\"low\",\"decision\":\"allow\"}")))
    (is (equal "low" (auto-review-decision-risk decision)))
    (is (equal "allow" (auto-review-decision-decision decision)))
    (is (null (auto-review-decision-reason decision))))
  (is (equal "medium"
             (auto-review-decision-risk
              (parse-decision "{\"risk\":\"medium\",\"decision\":\"allow\"}"))))
  (is (equal "medium"
             (auto-review-decision-risk
              (parse-decision "{\"risk\":\"medium\",\"decision\":\"deny\"}"))))
  (is (equal "high"
             (auto-review-decision-risk
              (parse-decision "{\"risk\":\"high\",\"decision\":\"deny\"}"))))
  (let ((decision (parse-decision
                   "{\"risk\":\"high\",\"decision\":\"deny\",\"reason\":\"exfiltration\"}")))
    (is (equal "high" (auto-review-decision-risk decision)))
    (is (equal "exfiltration" (auto-review-decision-reason decision)))))

(test forbidden-combinations-are-refused
  ;; A reason on an allow.
  (signals error (parse-decision "{\"risk\":\"low\",\"decision\":\"allow\",\"reason\":\"fine\"}"))
  ;; Low with deny, high with allow.
  (signals error (parse-decision "{\"risk\":\"low\",\"decision\":\"deny\"}"))
  (signals error (parse-decision "{\"risk\":\"high\",\"decision\":\"allow\"}"))
  ;; A reason on a two-member deny is a member count mismatch.
  (signals error (parse-decision "{\"risk\":\"medium\",\"decision\":\"deny\",\"reason\":5}"))
  ;; Unknown members and shapes.
  (signals error (parse-decision "{\"risk\":\"low\",\"decision\":\"allow\",\"extra\":1}"))
  (signals error (parse-decision "[]"))
  (signals error (parse-decision "null"))
  (signals error (parse-decision "not json"))
  ;; A member that appears twice is refused even though JSON.parse kept the last.
  (signals error (parse-decision "{\"risk\":\"high\",\"risk\":\"low\",\"decision\":\"allow\"}")))

(test the-member-count-sees-only-the-top-level
  (is (= 2 (top-level-member-count "{\"risk\":\"low\",\"decision\":\"allow\"}")))
  ;; A colon inside a string value is not a member.
  (is (= 1 (top-level-member-count "{\"reason\":\"a: b: c\"}")))
  ;; A nested object's members are not counted.
  (is (= 2 (top-level-member-count "{\"a\":{\"b\":1,\"c\":2},\"d\":3}")))
  ;; Escaped quotes inside a string do not end it early.
  (is (= 1 (top-level-member-count "{\"reason\":\"say \\\"hi\\\": ok\"}"))))

(test a-denial-answers-the-persisted-error-shape
  (let ((denial (auto-review-denial
                 (parse-decision "{\"risk\":\"high\",\"decision\":\"deny\",\"reason\":\"no\"}"))))
    (is (equal "AutoReviewDeniedError" (getf denial :name)))
    (is (equal "AUTO_REVIEW_DENIED" (getf denial :code)))
    (is (equal "no" (getf denial :reason))))
  (let ((denial (auto-review-denial (parse-decision "{\"risk\":\"medium\",\"decision\":\"deny\"}"))))
    (is (equal "AutoReviewDeniedError" (getf denial :name)))
    (is (null (getf denial :reason)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests auto-review-suite "Harness auto-review Common Lisp port")

;;; ---------------------------------------------------------------------------
;;; The source roles
;;; ---------------------------------------------------------------------------

(defun review-session (&key (id "review-session") origin parent)
  (session-create
   id
   :header (append (list :version +session-format-version+ :id id
                         :created-at 0 :is-seeded nil)
                   (when origin (list :origin origin))
                   (when parent (list :parent-session parent)))))

(defun review-agent (session)
  (make-instance 'agent :id "review-agent" :session session :inbox nil :ctx nil))

(test a-browser-prompt-is-distinguished-by-its-rpc-id
  (is (browser-prompt-p (list :kind :user :rpc-id "rpc-1")))
  (is (not (browser-prompt-p (list :kind :user))))
  (is (not (browser-prompt-p (list :kind :agent-message :rpc-id "rpc-1")))))

(test the-role-words-follow-the-source
  (let* ((session (review-session :parent "parent"))
         (agent (review-agent session))
         (prompts (creation-prompts agent (coerce (session-events session) 'list))))
    ;; A Session whose user text came from any transport is the current task.
    (is (equal "user-instruction"
               (text-role (list :kind :user) 0 prompts session)))
    ;; A direct-parent message keeps its subordinate role.
    (is (equal "direct-parent-instruction"
               (text-role (list :kind :agent-message :sender-session-id "parent")
                          0 prompts session)))
    (is (equal "checkpoint"
               (text-role (list :kind :compact-checkpoint) 0 prompts session)))
    (is (equal "fact"
               (text-role (list :kind :agent-instructions) 0 prompts session)))))

(test a-childs-creation-prompt-is-subordinate
  (let* ((session (review-session :origin :subagent :parent "parent"))
         (agent (review-agent session)))
    (session-append session :subagent/descriptor (list :version 1 :mode :continuable))
    (session-append session :user/message
                    (create-user-message (vector (list :type :text :text "child task"))
                                         (list :kind :user))
                    :surface-op :append)
    (let* ((events (coerce (session-events session) 'list))
           (prompts (creation-prompts agent events))
           (seq (event-seq (second events))))
      (is (eql seq (review-creation-prompts-own prompts)))
      (is (equal "direct-parent-instruction"
                 (text-role (list :kind :user) seq prompts session))))))

;;; ---------------------------------------------------------------------------
;;; The reviewer snapshot
;;; ---------------------------------------------------------------------------

(defun j (object name)
  "NAME's value in the string-keyed OBJECT."
  (json-object-field object name))

(defun assembly-session (&key (header t))
  "One Session whose surface holds a user task and the pending native call."
  (let ((session (session-create
                  "assembly"
                  :header (list :version +session-format-version+ :id "assembly"
                                :created-at 0 :is-seeded nil))))
    (when header
      (session-append
       session :request/header
       (list :header (list :config (list :provider "mock" :model "mock")
                           :tools (vector (list :name "echo" :description "Echo."
                                                :parameters (list :type "object")))))))
    (session-append session :user/message
                    (create-user-message (vector (list :type :text :text "do the thing"))
                                         (list :kind :user))
                    :surface-op :append)
    (session-append session :step/start (list :turn 1 :step 1))
    (session-append
     session :assistant/message
     (list :turn 1 :step 1
           :message (create-assistant-message
                     (vector (list :type :tool-call :id "c1" :name "echo"
                                   :arguments "{\"arg\":1}"))
                     "mock" "mock")
           :stream (vector))
     :surface-op :append)
    (session-append session :tool/call
                    (list :turn 1 :step 1 :call-id "c1" :name "echo"
                          :arguments "{\"arg\":1}"))
    session))

(defun assembly-exec (&key (name "echo") (arguments "{\"arg\":1}") parent)
  (list :name name :arguments (json-parse arguments)
        :call-id "c1" :root-call-id "c1" :parent parent))

(test the-snapshot-holds-the-route-history-and-pending-call
  (let* ((session (assembly-session))
         (agent (review-agent session))
         (snapshot (review-snapshot agent (assembly-exec) :cwd "/work")))
    (is (equal "mock" (j snapshot "provider")))
    (is (equal "mock" (j snapshot "model")))
    (is (equal "/work" (j snapshot "cwd")))
    (let* ((pending (j snapshot "pending"))
           (schema (j pending "schema")))
      (is (equal "echo" (j pending "name")))
      (is (equal "echo" (j schema "name")))
      (is (equal "tool-schema" (j schema "kind"))))
    (let ((history (coerce (j snapshot "history") 'vector)))
      ;; The user task is retained; the pending assistant call is not history.
      (is (= 1 (length history)))
      (is (equal "user-message" (j (aref history 0) "kind")))
      (is (equal "user-instruction" (j (aref history 0) "role"))))))

(test the-messages-put-the-environment-first-and-end-with-the-pending-action
  (let* ((session (assembly-session))
         (agent (review-agent session))
         (messages (review-messages (review-snapshot agent (assembly-exec) :cwd "/work"))))
    (is (= 3 (length messages)))
    (flet ((text-of (message)
             (j (aref (j message "content") 0) "text")))
      (is (equal "user" (j (aref messages 0) "role")))
      (is (search "ENVIRONMENT" (text-of (aref messages 0))))
      (is (search "do the thing" (text-of (aref messages 1))))
      (is (search "tool-schema" (text-of (aref messages 2)))))))

(test a-refused-snapshot-either-lacks-its-route-or-disagrees-with-the-log
  (flet ((error-text (thunk)
           (handler-case (progn (funcall thunk) "")
             (error (condition) (princ-to-string condition)))))
    (let ((agent (review-agent (assembly-session :header nil))))
      (is (search "no complete request-header route"
                  (error-text (lambda ()
                                (review-snapshot agent (assembly-exec) :cwd "/work"))))))
    (let ((agent (review-agent (assembly-session))))
      (is (search "disagrees with its logged action"
                  (error-text (lambda ()
                                (review-snapshot agent (assembly-exec :name "other")
                                                 :cwd "/work")))))
      (is (search "PTC inner calls are not assembled"
                  (error-text (lambda ()
                                (review-snapshot agent
                                                 (assembly-exec :parent "root")
                                                 :cwd "/work"))))))))
