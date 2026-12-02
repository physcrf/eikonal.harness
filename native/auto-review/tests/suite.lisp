;;;; suite.lisp --- the reviewer protocol

(in-package #:eikonal.harness.native.auto-review/tests)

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
         (prompts (creation-prompts agent (coerce (session-events session 0 nil :decode nil) 'list))))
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
    (let* ((events (coerce (session-events session 0 nil :decode nil) 'list))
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
             (getf (aref (getf message :content) 0) :text)))
      (is (equal "user" (getf (aref messages 0) :role)))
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

;;; ---------------------------------------------------------------------------
;;; The review gate
;;; ---------------------------------------------------------------------------

(defun chunks (&rest entries) (coerce entries 'vector))

(defun text-block-chunks (text)
  (chunks (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)
          (list :type :block-end :index 0
                :block (list :type :text :text text))
          (list :type :finish :reason (list :kind :stop))))

(test the-reader-accepts-reasoning-then-one-text-block-and-refuses-the-rest
  (let ((allow "{\"risk\":\"low\",\"decision\":\"allow\"}"))
    (is (equal "allow" (auto-review-decision-decision
                        (read-review-decision (text-block-chunks allow)))))
    (is (equal "allow"
               (auto-review-decision-decision
                (read-review-decision
                      (chunks (list :type :block-start :index 0 :block-type :reasoning)
                              (list :type :reasoning-delta :index 0 :text "thinking")
                              (list :type :block-end :index 0
                                    :block (list :type :reasoning :text "thinking"))
                              (list :type :block-start :index 1 :block-type :text)
                              (list :type :text-delta :index 1 :text allow)
                              (list :type :block-end :index 1
                                    :block (list :type :text :text allow))
                              (list :type :finish :reason (list :kind :stop))))))))
  (flet ((error-text (thunk)
           (handler-case (progn (funcall thunk) "")
             (error (condition) (princ-to-string condition)))))
    (is (search "ended with error"
                (error-text (lambda ()
                              (read-review-decision
                               (chunks (list :type :finish
                                             :reason (list :kind :error
                                                           :failure (list :message "boom")))))))))
    (is (search "no terminal finish"
                (error-text (lambda ()
                              (read-review-decision (text-block-chunks-prose))))))
    (is (search "reasoning blocks followed by exactly one text block"
                (error-text (lambda ()
                              (read-review-decision
                               (chunks (list :type :block-start :index 0 :block-type :text)
                                       (list :type :text-delta :index 0 :text "a")
                                       (list :type :block-end :index 0
                                             :block (list :type :text :text "a"))
                                       (list :type :block-end :index 1
                                             :block (list :type :text :text "b"))
                                       (list :type :finish
                                             :reason (list :kind :stop))))))))))

(defun text-block-chunks-prose ()
  (chunks (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text "hello")))

(defun gate-services (&key (preset "auto")
                            (decision (make-auto-review-decision :decision "allow"))
                            (override nil) (accepting t) (review-error nil))
  (list :presets nil
        :approval nil
        :sessions nil
        :shown (make-hash-table :test #'equal)
        :accepting accepting
        :lifecycle nil
        :fuse (lambda (exec lifecycle) (declare (ignore lifecycle)) (execution-signal exec))
        :current-preset (lambda (session) (declare (ignore session)) preset)
        :approval-override (lambda (session) (declare (ignore session)) override)
        :accepting-p (lambda () accepting)
        :review (lambda (agent exec signal shown)
                  (declare (ignore agent exec signal shown))
                  (when review-error (error review-error))
                  decision)))

(defun gate-agent ()
  (let ((session (session-create "gate" :header
                                 (list :version +session-format-version+ :id "gate"
                                       :created-at 0 :is-seeded nil))))
    (make-instance 'agent :id "gate" :session session :inbox nil :ctx nil)))

(defun gate-exec (&key (name "echo") parent agent)
  (list :name name :arguments (list) :call-id "c1" :root-call-id "c1"
        :parent parent :agent (or agent (gate-agent)) :signal nil))

(test an-allowed-review-keeps-the-downstream-decision
  (let* ((services (gate-services :decision (make-auto-review-decision :decision "allow")))
         (downstream (lambda () (list :kind :allow))))
    (is (eq :allow (getf (review-exec services (gate-exec) downstream) :kind))))
  (is (eq :allow (getf (review-exec (gate-services :preset "ask")
                                   (gate-exec)
                                   (lambda () (list :kind :allow)))
                       :kind))))

(test a-denial-is-final-under-never-and-asks-the-user-otherwise
  (let* ((services (gate-services :decision (make-auto-review-decision :decision "deny" :reason "risky")
                                  :override :never))
         (decision (review-exec services (gate-exec) (lambda () (list :kind :allow)))))
    (is (eq :deny (getf decision :kind)))
    (is (equal +auto-review-denied-code+ (getf (getf decision :info) :code)))
    (is (equal "risky" (getf (getf decision :info) :reason))))
  (let* ((services (gate-services :decision (make-auto-review-decision
                                             :decision "deny" :reason "risky")))
         (decision (review-exec services (gate-exec) (lambda () (list :kind :allow)))))
    (is (eq :ask (getf decision :kind)))
    (is (search "Auto review denied tool" (getf decision :reason)))
    (is (search "risky" (getf decision :reason))))
  ;; A downstream denial wins over the question.
  (let* ((services (gate-services :decision (make-auto-review-decision :decision "deny")))
         (decision (review-exec services (gate-exec)
                                (lambda () (list :kind :deny :reason "downstream")))))
    (is (eq :deny (getf decision :kind)))
    (is (equal "downstream" (getf decision :reason)))))

(test a-review-failure-is-its-own-denial-and-a-closing-gate-cancels
  (let* ((services (gate-services :review-error "llm down"))
         (decision (review-exec services (gate-exec) (lambda () (list :kind :allow)))))
    (is (eq :deny (getf decision :kind)))
    (is (equal +auto-review-failed-code+ (getf (getf decision :info) :code)))
    (is (search "llm down" (getf decision :reason))))
  (is (eq :cancel (getf (review-exec (gate-services :accepting nil)
                                     (gate-exec)
                                     (lambda () (list :kind :allow)))
                        :kind))))

(test the-outer-run-code-and-agentless-calls-skip-the-gate
  (let ((calls 0))
    (review-exec (gate-services :decision (make-auto-review-decision :decision "deny"))
                 (gate-exec :name "run_code")
                 (lambda () (incf calls) (list :kind :allow)))
    (is (= 1 calls)))
  (let ((calls 0))
    (review-exec (gate-services) (gate-exec :agent '())
                 (lambda () (incf calls) (list :kind :allow)))
    (is (= 1 calls))))

;;; ---------------------------------------------------------------------------
;;; classify-risk over a scripted llm stream
;;; ---------------------------------------------------------------------------

(defclass review-scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor review-adapter-script)
   (requests :initform '() :accessor review-adapter-requests))
  (:documentation "An adapter replaying one reviewer reply and remembering the request."))

(defmethod adapter-stream ((adapter review-scripted-adapter) options &key on-chunk)
  (declare (ignore on-chunk))
  (push options (review-adapter-requests adapter))
  (let ((entry (pop (review-adapter-script adapter))))
    (unless entry (error "scripted reviewer: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

(defun review-reply (text)
  (chunks (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)
          (list :type :block-end :index 0 :block (list :type :text :text text))
          (list :type :finish :reason (list :kind :stop))))

(defun classify-context ()
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.agent-loop-testkit:mount-agent-loop-test-dependencies ctx)
    ctx))

(test classify-risk-sends-the-snapshot-through-llm-stream
  (let* ((ctx (classify-context))
         (adapter (make-instance 'review-scripted-adapter
                                 :script (list (review-reply
                                                "{\"risk\":\"low\",\"decision\":\"allow\"}"))))
         (session (assembly-session))
         (agent (review-agent session))
         (shown (make-hash-table :test #'equal))
         (before (length (session-events session 0 nil :decode nil))))
    (eikonal.harness.native.llm:llm-register-adapter ctx (list "mock") adapter)
    (let ((decision (classify-risk
                     (list :llm (eikonal.harness.native.compat:host-service
                                 ctx 'eikonal.harness.native.llm:llm)
                           :working-directory nil)
                     agent (assembly-exec) nil shown :cwd "/work")))
      (is (equal "allow" (auto-review-decision-decision decision)))
      (is (equal "low" (auto-review-decision-risk decision))))
    (let* ((request (first (review-adapter-requests adapter))))
      (is (equal "auto-review" (getf request :purpose)))
      (is (equal "mock" (getf request :provider)))
      (is (equal 0 (getf request :temperature)))
      (is (equal +review-policy+ (getf request :system)))
      (is (equal "assembly" (getf request :session-id)))
      ;; The review request never enters the Session log.
      (is (= before (length (session-events session 0 nil :decode nil)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(defclass stub-presets ()
  ((admits :initform '() :accessor stub-presets-admits))
  (:documentation "A permission-presets stand-in recording the Auto registration."))

(defmethod permission-preset-service-register-auto ((service stub-presets) ctx admit)
  "Record ADMIT, answering the disposer that withdraws it."
  (declare (ignore ctx))
  (push admit (stub-presets-admits service))
  (lambda ()
    (setf (stub-presets-admits service)
          (remove admit (stub-presets-admits service) :test #'eq))))

(defmethod permission-preset-service-current ((service stub-presets) session)
  "A preset that is not Auto, so the gate passes the caller's decision through."
  (declare (ignore service session))
  "ask")

(test the-native-service-installs-and-withdraws-its-registrations
  ;; The instance is constructed from the services a composition supplies; the
  ;; case checks the three registrations and their withdrawal rather than a
  ;; plugin registry entry, which no longer exists.
  (let* ((ctx (cordis:make-context))
         (presets (make-instance 'stub-presets))
         (sessions (eikonal.harness.native.session:make-session-store))
         (service (make-auto-review-service
                   :context ctx :llm nil :presets presets :sessions sessions)))
    (is (eq service (activate service)))
    (is (= 3 (length (auto-review-service-disposers service))))
    (is (= 1 (length (stub-presets-admits presets))))
    ;; The listener is on the pre-execute waterfall: a non-Auto preset passes the
    ;; sequence's own continuation through unchanged.
    (let ((decision (cordis:context-waterfall
                     ctx 'tools/pre-execute (gate-exec)
                     (lambda (&rest arguments)
                       (declare (ignore arguments))
                       (list :kind :allow)))))
      (is (eq :allow (getf decision :kind))))
    (deactivate service)
    (is (null (auto-review-service-disposers service)))
    (is (null (stub-presets-admits presets)))))
