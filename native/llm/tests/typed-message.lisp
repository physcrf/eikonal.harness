;;;; typed-message.lisp --- the typed message codec

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +typed-text-block+
  (vector (list :type :text :text "hello"))
  "One text block, as a message carries it.")

(defun typed-user-plist ()
  (list :id "m1" :role :user :content +typed-text-block+
        :source (list :kind :user)))

(test decodes-a-user-message-and-encodes-it-byte-for-byte
  (let* ((plist (typed-user-plist))
         (message (decode-message plist)))
    (is (typep message 'user-message))
    (is (equal "m1" (message-id message)))
    (is (eq :user (message-role message)))
    (is (eq :user (message-source-kind (message-source message))))
    (is (equalp plist (encode-message message)))))

(test decodes-an-assistant-message-with-a-model-source
  (let* ((plist (list :id "m2" :role :assistant :content +typed-text-block+
                      :source (list :kind :model :provider "deepseek" :model "chat")))
         (message (decode-message plist)))
    (is (typep message 'assistant-message))
    (is (equal "deepseek" (message-source-provider (message-source message))))
    (is (equalp plist (encode-message message)))))

(test decodes-a-tool-message-with-its-call-id-and-error
  (let* ((plist (list :id "m3" :role :tool :tool-call-id "c1"
                      :content +typed-text-block+
                      :source (list :kind :tool :call-id "c1")
                      :is-error t))
         (message (decode-message plist)))
    (is (typep message 'tool-result-message))
    (is (equal "c1" (message-tool-call-id message)))
    (is (eq t (message-is-error message)))
    (is (equalp plist (encode-message message)))))

(test decodes-a-request-only-user-input-without-id-or-source
  (let* ((plist (list :role :user :content +typed-text-block+))
         (message (decode-message plist)))
    (is (typep message 'user-message))
    (is (null (message-id message)))
    (is (null (message-source message)))
    (is (equalp plist (encode-message message)))))

(test an-unknown-role-survives-as-a-raw-message
  (let* ((plist (list :id "m4" :role :plugin/custom :content +typed-text-block+
                      :source (list :kind :plugin :plugin "p")))
         (message (decode-message plist)))
    (is (typep message 'raw-message))
    (is (eq :plugin/custom (message-role message)))
    (is (equalp plist (encode-message message)))))

;;; ---------------------------------------------------------------------------
;;; Object constructors
;;; ---------------------------------------------------------------------------

(test object-constructors-answer-typed-messages
  (let ((user (make-user-message +typed-text-block+ (list :kind :user)))
        (assistant (make-assistant-message +typed-text-block+ "p" "m" (list :v 1)))
        (system (make-system-message "prompt"))
        (tool (make-tool-result-message "c1" +typed-text-block+ t)))
    (is (typep user 'user-message))
    (is (typep assistant 'assistant-message))
    (is (typep system 'system-message))
    (is (typep tool 'tool-result-message))
    (is (stringp (message-id user)))
    (is (eq :user (message-role user)))
    (is (equal "p" (message-source-provider (message-source assistant))))
    (is (equal "m" (message-source-model (message-source assistant))))
    (is (equal (list :v 1) (message-source-replay-state (message-source assistant))))
    (is (eq :system-prompt (message-source-kind (message-source system))))
    (is (equal "c1" (message-tool-call-id tool)))
    (is (eq t (message-is-error tool)))
    (is (equalp (list :id (message-id user) :role :user
                      :content +typed-text-block+ :source (list :kind :user))
                (encode-message user)))))

(test %plist-set-replaces-a-field-on-a-typed-message
  (let* ((message (make-user-message +typed-text-block+ (list :kind :user)))
         (replaced (eikonal.harness.native.llm::%plist-set
                    message :content (vector (list :type :text :text "changed")))))
    (is (typep replaced 'user-message))
    (is (equal "changed" (content-block-text (aref (message-content replaced) 0))))
    (is (equal "hello" (content-block-text (aref (message-content message) 0))))
    (is (equal (message-id message) (message-id replaced)))
    (is (equalp (list :id (message-id replaced) :role :user
                      :content (vector (list :type :text :text "changed"))
                      :source (list :kind :user))
                (encode-message replaced)))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------

(test prints-a-message-without-its-content
  "The printer names the role, id, and block count; the text stays out."
  (let* ((message (decode-message (typed-user-plist)))
         (printed (princ-to-string message))
         (described (with-output-to-string (stream) (describe message stream))))
    (is (search "USER-MESSAGE" printed))
    (is (search "id=m1" printed))
    (is (search "blocks=1" printed))
    (is (not (search "hello" printed)))
    (is (search "role: user" described))
    (is (search "wire: source plist" described))))
