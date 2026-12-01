;;;; message.lisp --- message identity and construction

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defun text-block (text)
  "A :TEXT block carrying TEXT."
  (list :type :text :text text))

(test create-user-message-mints-an-identity-and-detaches
  ;; The caller keeps its own plist and vector; the message shares neither, which
  ;; is what stands in for the original's structuredClone plus deepFreeze.
  (let* ((content (vector (text-block "original")))
         (source (list :kind :plugin :plugin "test"))
         (message (create-user-message content source)))
    (is (stringp (message-id message)))
    (is (plusp (length (message-id message))))
    (is (eq :user (message-role message)))
    (is (not (eq content (message-content message))))
    (is (not (eq source (message-source message))))
    (is (same source (message-source message)))
    (setf (getf (aref content 0) :text) "caller mutation")
    (is (same "original" (content-block-text (aref (message-content message) 0))))))

(test create-message-mints-a-distinct-identity-each-time
  (let ((content (vector (text-block "x")))
        (source (list :kind :plugin :plugin "test")))
    (is (not (equal (message-id (create-message :user content source))
                    (message-id (create-message :user content source)))))))

(test freeze-message-keeps-an-existing-identity
  (let* ((message (list :id "existing"
                        :role :assistant
                        :content (vector (text-block "answer"))
                        :source (list :kind :model :provider "test" :model "test")))
         (frozen (freeze-message message)))
    (is (not (eq message frozen)))
    (is (same "existing" (message-id frozen)))
    (is (eq :assistant (message-role frozen)))
    (is (same (message-content message) (message-content frozen)))))

(test create-assistant-message-fixes-the-role-and-source-kind
  (let ((message (create-assistant-message (vector (text-block "answer"))
                                           "test-provider" "test-model"
                                           (list :request 1))))
    (is (eq :assistant (message-role message)))
    (is (eq :model (message-source-kind (message-source message))))
    (is (same "test-provider" (message-source-provider (message-source message))))
    (is (same "test-model" (message-source-model (message-source message))))
    (is (same (list :request 1) (message-source-replay-state (message-source message))))
    (is (plusp (length (message-id message))))))

(test create-assistant-message-omits-an-absent-replay-state
  (let ((message (create-assistant-message (vector (text-block "answer"))
                                           "p" "m")))
    (is (not (member :replay-state (message-source message))))))

(test create-system-message-records-an-empty-prompt-as-no-content
  (let ((empty (create-system-message "" "test"))
        (prompted (create-system-message "hi" "test")))
    (is (eq :system (message-role empty)))
    (is (zerop (length (message-content empty))))
    (is (same (list :kind :system-prompt :plugin "test") (message-source empty)))
    (is (= 1 (length (message-content prompted))))
    (is (same "hi" (content-block-text (aref (message-content prompted) 0))))))

(test create-tool-result-message-couples-the-call-identity
  ;; The answer is its own :TOOL message; the call id is written twice from one
  ;; argument, once as the source the message is attributed to and once as the
  ;; message field the V4 transcript reads.
  (let* ((content (vector (text-block "result")))
         (message (create-tool-result-message "call-1" content nil)))
    (is (eq :tool (message-role message)))
    (is (same (list :kind :tool :call-id "call-1") (message-source message)))
    (is (same "call-1" (message-source-call-id (message-source message))))
    (is (same "call-1" (message-tool-call-id message)))
    (is (same content (message-content message)))
    (is (not (message-is-error message)))
    (is (not (member :is-error (encode-message message))))))

(test create-tool-message-states-one-native-tool-role-answer
  ;; The V4 transcript carries the answer as its own :TOOL message rather than as
  ;; a user message wrapping a tool-result block.
  (let* ((content (vector (text-block "ok")))
         (message (create-tool-message "call-1" content nil))
         (failed (create-tool-message "call-2" content t)))
    (is (eq :tool (message-role message)))
    (is (same "call-1" (getf message :tool-call-id)))
    (is (same (list :kind :tool :call-id "call-1") (message-source message)))
    (is (same content (message-content message)))
    (is (not (member :is-error message)))
    (is (eq t (getf failed :is-error)))
    (is (not (equal (message-id message) (message-id failed))))))

(test the-failure-marker-is-spelled-as-the-released-session-format
  ;; The block field is the session format's own, not a Lisp-flavoured spelling of
  ;; it: the v2-to-v3 encoder requires `:IS-ERROR' beside a `tool/result' whose
  ;; data states `error', so a producer writing anything else makes the encoder
  ;; refuse the event and the turn that produced it dies.  This is the one field
  ;; where a rename inside the LLM layer reaches the durable format, so it is
  ;; pinned here rather than left to the encoder's own suite.
  (let ((message (create-tool-result-message
                  "call-1" (vector (text-block "boom")) t)))
    ;; The native message states the failure itself; the released block spelling
    ;; is still readable for a log this port wrote earlier.
    (is (eq t (message-is-error message)))
    (is (not (member :error-p (encode-message message))))
    (is (content-block-error-p (list :type :tool-result :error-p t)))))

(test a-message-that-cannot-cross-the-json-boundary-is-refused
  (let ((content (vector (text-block "x")))
        (source (list :kind :plugin :plugin "test")))
    (signals error (create-user-message content (list :kind :plugin :plugin (lambda () nil))))
    (is (stringp (message-id (create-user-message content source))))))

(test bound-context-summary-ellipsizes-past-the-bound
  (let ((at-bound (make-string +context-summary-max-chars+ :initial-element #\a))
        (over-bound (make-string (1+ +context-summary-max-chars+) :initial-element #\a)))
    (is (eq at-bound (bound-context-summary at-bound)))
    (let ((bounded (bound-context-summary over-bound)))
      (is (= +context-summary-max-chars+ (length bounded)))
      (is (char= #\… (char bounded (1- +context-summary-max-chars+)))))))

(test reading-a-message-source-that-declares-no-form
  ;; An absent form is the documented default, presented as opaque content.
  (let ((plugin (list :kind :plugin :plugin "p"))
        (notice (list :kind :plugin :plugin "p" :form :notice :summary "s")))
    (is (null (message-source-form plugin)))
    (is (eq :notice (message-source-form notice)))
    (is (same "s" (message-source-summary notice)))
    (is (null (message-source-sections notice)))))

(test reading-a-snapshot-sources-sections
  (let ((source (list :kind :plugin :plugin "p" :form :snapshot
                      :sections (vector (list :name "workspace" :text "files")))))
    (is (= 1 (length (message-source-sections source))))
    (is (same "workspace" (context-snapshot-section-name
                            (aref (message-source-sections source) 0))))
    (is (same "files" (context-snapshot-section-text
                        (aref (message-source-sections source) 0))))))
