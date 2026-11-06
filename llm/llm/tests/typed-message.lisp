;;;; typed-message.lisp --- the typed message codec

(in-package #:eikonal.harness.llm.llm/tests)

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
