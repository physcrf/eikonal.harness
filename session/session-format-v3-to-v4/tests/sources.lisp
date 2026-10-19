;;;; sources.lisp --- the declared message traversal and the source conversion

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

;;; ---------------------------------------------------------------------------
;;; map-event-messages
;;; ---------------------------------------------------------------------------

(test returns-events-whose-data-is-not-an-object
  (let ((row (event :turn/start "nope")))
    (is (eq row (map-event-messages row #'identity)))))

(test transforms-the-user-message-payload-and-preserves-identity-when-unchanged
  (let* ((message (user-message))
         (row (event :user/message message)))
    (is (eq row (map-event-messages row #'identity)))
    (is (same (changed-id message)
               (getf (map-event-messages row #'changed-id) :data)))))

(test transforms-the-message-payload-of-system-assistant-and-tool-rows
  (let* ((message (list :id "s" :role :system
                        :source (list :kind :system-prompt) :content (vector)))
         (row (event :system/message (list :turn 1 :step 1 :message message))))
    (is (eq row (map-event-messages row #'identity)))
    (is (same (changed-id message)
               (getf (getf (map-event-messages row #'changed-id) :data) :message)))
    ;; The same payload slot on the other two single-message events.
    (dolist (type '(:assistant/message :tool/result))
      (let ((row (event type (list :message message))))
        (is (eq row (map-event-messages row #'identity)))
        (is (same (changed-id message)
                   (getf (getf (map-event-messages row #'changed-id) :data)
                         :message)))))))

(test refuses-a-message-payload-that-is-not-an-object
  (is (signalled-with "requires a message"
                      (lambda ()
                        (map-event-messages
                         (event :system/message (list :message "nope"))
                         #'identity)))))

(test transforms-message-arrays-on-spliced-and-title-request-rows
  (let ((message (user-message)))
    (let ((spliced (event :agent/inbox/spliced
                          (list :target :next-turn :start 0
                                :inserted (vector message)))))
      (is (eq spliced (map-event-messages spliced #'identity)))
      (is (same (vector (changed-id message))
                 (getf (getf (map-event-messages spliced #'changed-id) :data)
                       :inserted))))
    (let ((title (event :session/title-llm-request
                        (list :messages (vector message)))))
      (is (eq title (map-event-messages title #'identity)))
      (is (same (vector (changed-id message))
                 (getf (getf (map-event-messages title #'changed-id) :data)
                       :messages))))))

(test refuses-a-message-array-that-is-not-an-array-and-members-that-are-not-objects
  (is (signalled-with "requires message array"
                      (lambda ()
                        (map-event-messages
                         (event :agent/inbox/spliced (list :inserted "nope"))
                         #'identity))))
  (is (signalled-with "requires message objects"
                      (lambda ()
                        (map-event-messages
                         (event :agent/inbox/spliced (list :inserted (vector "nope")))
                         #'identity)))))

(test returns-unrelated-events-unchanged
  (let ((row (event :turn/start (list :turn 1))))
    (is (eq row (map-event-messages row #'identity)))))

;;; ---------------------------------------------------------------------------
;;; rewrite-plugin-source
;;; ---------------------------------------------------------------------------

(test rewrites-renamed-and-role-sensitive-producers-dropping-the-plugin-field
  (is (same (list :kind :ptc-mode)
             (rewrite-plugin-source (list :kind :plugin :plugin "tools-ptc") 1 :user)))
  (is (same (list :kind :ptc-mode)
             (rewrite-plugin-source (list :kind :plugin :plugin "tools-code-mode") 1 :user)))
  (is (same (list :kind :system-prompt)
             (rewrite-plugin-source
              (list :kind :plugin :plugin "@deepseek-ai/dsh-system-prompt") 1 :system)))
  (is (same (list :kind :runtime-context)
             (rewrite-plugin-source
              (list :kind :plugin :plugin "@deepseek-ai/dsh-system-prompt") 1 :user)))
  (is (same (list :kind (intern "PLUGIN:EXTERNAL" :keyword) :extra t)
             (rewrite-plugin-source
              (list :kind :plugin :plugin "external" :extra t) 1 :user))))

(test refuses-a-plugin-field-that-is-not-a-string
  (dolist (plugin (list nil 7))
    (is (signalled-with "not canonical"
                        (lambda ()
                          (rewrite-plugin-source
                           (list :kind :plugin :plugin plugin) 3 :user))))))

(test namespaces-external-plugin-names-while-retaining-released-first-party-producers
  (dolist (plugin '("plugin" "user" "model" "tool" "system-prompt"
                    "runtime-context" "compact-checkpoint" "ptc-mode"
                    "compact-basic" "auto-review"))
    (is (same (list :kind (intern (string-upcase (format nil "PLUGIN:~a" plugin)) :keyword))
               (rewrite-plugin-source (list :kind :plugin :plugin plugin) 3 :user))
        "~a should be namespaced" plugin))
  (is (same (list :kind :agent-instructions :form "instructions" :changes (vector))
             (rewrite-plugin-source
              (list :kind :plugin :plugin "agent-instructions"
                    :form "instructions" :changes (vector))
              3 :user)))
  (is (same (list :kind :tool-jobs)
             (rewrite-plugin-source (list :kind :plugin :plugin "tool-jobs") 3 :user)))
  (is (same (list :kind :system-prompt)
             (rewrite-plugin-source
              (list :kind :plugin :plugin "@deepseek-ai/dsh-system-prompt") 3 :system))))

;;; ---------------------------------------------------------------------------
;;; rewrite-v3-message-source
;;; ---------------------------------------------------------------------------

(test converts-plugin-wrappers-and-retains-direct-kinds
  (is (same (list :kind :user)
             (rewrite-v3-message-source (list :kind :user) 2 :user)))
  (is (same (list :kind :compact-checkpoint)
             (rewrite-v3-message-source (list :kind :plugin :plugin "compact")
                                        2 :user)))
  (is (same (list :kind (intern "PLUGIN:ACME" :keyword) :extra 1)
             (rewrite-v3-message-source
              (list :kind :plugin :plugin "acme" :extra 1) 2 :user))))

(test refuses-a-source-without-a-nonempty-kind
  (dolist (source (list (list :kind nil) (list :kind "") (list)))
    (is (signalled-with "requires a nonempty kind"
                        (lambda ()
                          (rewrite-v3-message-source source 5 :user))))))
