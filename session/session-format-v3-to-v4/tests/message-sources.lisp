;;;; message-sources.lisp --- native V4 producer attribution

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun user-event (source)
  "One user/message row carrying SOURCE."
  (event :user/message
         (list :id "u" :role :user :source source
               :content (vector (list :type "text" :text "hello")))))

(test rejects-missing-malformed-empty-and-retired-source-kinds
  (dolist (source (list nil (vector) +empty-object+ (list :kind "")
                        (list :kind 1)
                        (list :kind :plugin :plugin "compact")))
    (is (signalled-with "producer-owned source kind"
                        (lambda ()
                          (assert-v4-message-sources (user-event source))))
        "~s should be refused" source)))

(test accepts-direct-and-external-producer-kinds
  (dolist (source (list (list :kind :user)
                        (list :kind :model)
                        (list :kind (intern "PLUGIN:ACME" :keyword))
                        (list :kind "acme")))
    (let ((row (user-event source)))
      (is (eq row (assert-v4-message-sources row))
          "~s should be accepted" source))))

(test rejects-retired-wrappers-in-every-declared-message-slot
  (let* ((wrapper (list :kind :plugin :plugin "compact"))
         (message (list :id "u" :role :user :source wrapper :content (vector)))
         (rows (list (user-event wrapper)
                     (event :system/message (list :message message))
                     (event :assistant/message (list :message message))
                     (event :tool/result (list :message message))
                     (event :agent/inbox/spliced (list :inserted (vector message)))
                     (event :session/title-llm-request
                            (list :messages (vector message))))))
    (dolist (row rows)
      (is (signalled-with "producer-owned source kind"
                          (lambda () (assert-v4-source-row-admission row)))
          "~a should be refused" (getf row :type)))))

(test leaves-malformed-incomplete-rows-for-normal-scanner-corruption-handling
  (dolist (row (list nil
                     (event :user/message nil)
                     (event :system/message +empty-object+)
                     (event :agent/inbox/spliced (list :inserted nil))
                     (event :agent/inbox/spliced (list :inserted (vector nil)))
                     (event :session/title-llm-request
                            (list :messages (vector (list :id "u"))))
                     (event :external/event
                            (list :source (list :kind :plugin)))))
    (is (not (signalled-with "producer-owned"
                             (lambda () (assert-v4-source-row-admission row))))
        "~s should pass through" row)))
