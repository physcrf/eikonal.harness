;;;; suite.lisp --- Claude Code hook config parsing

(in-package #:eikonal.harness.experimental.hooks-claude-code/tests)

(def-suite hooks-claude-code-suite :description "Claude Code's hook config.")

(in-suite hooks-claude-code-suite)

(defun json (text)
  (eikonal.harness.util.json:json-parse text))

(defun group (parsed event &optional (index 0))
  (nth index (hooks-for-event (parsed-claude-config-config parsed) event)))

(test substitution-replaces-only-the-set-tokens
  (is (equal "run /plugin/x.sh --project /proj"
             (substitute-command "run ${CLAUDE_PLUGIN_ROOT}/x.sh --project ${CLAUDE_PROJECT_DIR}"
                                 "/plugin" "/proj")))
  ;; A token whose value is unset stays verbatim.
  (is (equal "run ${CLAUDE_PLUGIN_ROOT}/x.sh"
             (substitute-command "run ${CLAUDE_PLUGIN_ROOT}/x.sh" nil "/proj")))
  (is (equal "no tokens" (substitute-command "no tokens" nil nil))))

(test a-bare-event-map-parses-into-groups
  (let ((parsed (parse-claude-code-config
                 (json "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"check.sh\",\"timeout\":5}]}]}"))))
    (let ((groups (hooks-for-event (parsed-claude-config-config parsed) "PreToolUse")))
      (is (= 1 (length groups)))
      (let ((matcher (matcher-group-matcher (first groups))))
        (is (equal "Bash" (matcher-group-matcher (first groups)))))
      (let ((hooks (matcher-group-hooks (first groups))))
        (is (= 1 (length hooks)))
        (is (equal "check.sh" (command-hook-command (first hooks))))
        (is (= 5 (command-hook-timeout-sec (first hooks))))))
    (is (null (parsed-claude-config-skipped parsed)))))

(test a-settings-object-is-accepted-and-substitutions-apply
  (let ((parsed (parse-claude-code-config
                 (json "{\"hooks\":{\"SessionStart\":[{\"hooks\":[{\"command\":\"${CLAUDE_PLUGIN_ROOT}/start.sh\"}]}]}}")
                 :plugin-root "/plugin")))
    (let ((hook (first (matcher-group-hooks (group parsed "SessionStart")))))
      (is (equal "/plugin/start.sh" (command-hook-command hook)))
      ;; No timeout member means the default applies later.
      (is (null (command-hook-timeout-sec hook))))
    ;; A group without a matcher is match-all.
    (is (null (matcher-group-matcher (group parsed "SessionStart"))))))

(test non-command-hooks-are-skipped-and-reported
  (let ((parsed (parse-claude-code-config
                 (json "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"prompt\",\"prompt\":\"x\"},{\"command\":\"ok.sh\"}]}]}"))))
    (is (= 1 (length (matcher-group-hooks (group parsed "PreToolUse")))))
    (let ((skipped (parsed-claude-config-skipped parsed)))
      (is (= 1 (length skipped)))
      (is (equal "PreToolUse" (skipped-hook-event (first skipped))))
      (is (equal "prompt" (skipped-hook-type (first skipped)))))))

(test malformed-and-unsupported-entries-are-ignored
  (let ((parsed (parse-claude-code-config
                 (json "{\"PreToolUse\":[{\"hooks\":\"not an array\"},{\"hooks\":[{\"command\":5}]},{\"hooks\":[]}],\
\"NotAnEvent\":[{\"hooks\":[{\"command\":\"x\"}]}]}"))))
    ;; Nothing runnable, and nothing skipped: a hook without a command is malformed.
    (is (null (hooks-for-event (parsed-claude-config-config parsed) "PreToolUse")))
    (is (null (parsed-claude-config-skipped parsed))))
  ;; A non-object config has no groups at all.
  (is (null (hooks-for-event (parsed-claude-config-config
                              (parse-claude-code-config (json "[]")))
                             "PreToolUse"))))

(test matchers-are-discarded-for-events-with-no-subject
  (let ((parsed (parse-claude-code-config
                 (json "{\"UserPromptSubmit\":[{\"matcher\":\"Bash\",\"hooks\":[{\"command\":\"a\"}]}],\
\"Stop\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"b\"}]}]}"))))
    ;; The matcher is dropped, so an otherwise-invalid pattern cannot reject the group.
    (is (null (matcher-group-matcher (group parsed "UserPromptSubmit"))))
    (is (null (matcher-group-matcher (group parsed "Stop"))))))

(test an-invalid-regex-matcher-rejects-the-config
  (signals invalid-matcher-error
    (parse-claude-code-config
     (json "{\"PreToolUse\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"a\"}]}]}")))
  (handler-case
      (progn (parse-claude-code-config
              (json "{\"PreToolUse\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"a\"}]}]}"))
             (is nil "the config should have been refused"))
    (invalid-matcher-error (condition)
      (is (equal "PreToolUse" (invalid-matcher-error-event condition))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'hooks-claude-code-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Claude Code hook bridge Common Lisp port~%"
            passed)
    (unless passed
      (error "The Claude Code hook bridge test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; Payloads
;;;

(test every-payload-carries-the-identity-fields
  (dolist (payload (list (session-start-payload "s1" "startup")
                         (prompt-payload "s1" (vector (list :type :text :text "hi")))
                         (pre-tool-payload "s1" "Bash" (list "text" "x") "c1")
                         (post-tool-payload "s1" "Bash" '() "c1" (vector))
                         (stop-payload "s1")))
    (is (equal "s1" (json-object-field payload "session_id")))
    (is (equal "" (json-object-field payload "transcript_path")))
    (is (stringp (json-object-field payload "hook_event_name")))))

(test per-event-payloads-carry-their-own-fields
  (let ((payload (pre-tool-payload "s1" "Bash" (list "text" "ls") "c1")))
    (is (equal "PreToolUse" (json-object-field payload "hook_event_name")))
    (is (equal "Bash" (json-object-field payload "tool_name")))
    (is (equal "c1" (json-object-field payload "tool_use_id")))
    (is (equal "ls" (json-object-field (json-object-field payload "tool_input") "text"))))
  (let ((payload (post-tool-payload "s1" "Bash" '() "c1"
                                    (vector (list :type :text :text "out")
                                            (list :type :image :data "x")))))
    (is (equal "PostToolUse" (json-object-field payload "hook_event_name")))
    ;; Only text blocks contribute to the flattened response.
    (is (equal "out" (json-object-field payload "tool_response"))))
  (let ((payload (session-start-payload "s1" "resume")))
    (is (equal "resume" (json-object-field payload "source"))))
  (let ((payload (prompt-payload "s1" (vector (list :type :text :text "one")
                                              (list :type :text :text "two")))))
    (is (equal "onetwo" (json-object-field payload "prompt"))))
  (let ((payload (stop-payload "s1")))
    (is (eq nil (json-object-field payload "stop_hook_active")))))

(test subagent-payloads-name-the-agent-and-only-stop-states-the-loop-guard
  (let ((start (subagent-payload "SubagentStart" "s2" "a1"))
        (stop (subagent-payload "SubagentStop" "s2" "a1")))
    (is (equal "s2" (json-object-field start "session_id")))
    (is (equal "a1" (json-object-field start "agent_id")))
    (is (equal "general-purpose" (json-object-field start "agent_type")))
    ;; The loop guard is present only on the stop payload.
    (is (null (json-object-field start "stop_hook_active")))
    (is (eq nil (json-object-field stop "stop_hook_active")))
    (is (equal "SubagentStop" (json-object-field stop "hook_event_name")))))

(test handler-ids-are-stable-and-per-point
  (let* ((first (next-handler-id "PreToolUse"))
         (second (next-handler-id "PreToolUse"))
         (other (next-handler-id "Stop")))
    (is (equal 0 (search "claude-code:PreToolUse:" first)))
    (is (equal 0 (search "claude-code:PreToolUse:" second)))
    (is (not (equal first second)))
    (is (equal 0 (search "claude-code:Stop:" other)))))

(test the-hook-environment-always-exports-the-project-directory
  ;; The environment is a string-keyed JSON-style object, not a keyword plist.
  (is (equal "/proj" (eikonal.harness.util.json:json-object-field
                      (hook-environment "/proj") "CLAUDE_PROJECT_DIR")))
  ;; An omitted project directory still yields the variable.
  (is (equal "" (eikonal.harness.util.json:json-object-field
                 (hook-environment nil) "CLAUDE_PROJECT_DIR")))
  (is (equal "/plugin" (eikonal.harness.util.json:json-object-field
                        (hook-environment "/proj" :plugin-root "/plugin")
                        "CLAUDE_PLUGIN_ROOT")))
  (is (null (eikonal.harness.util.json:json-object-field
             (hook-environment "/proj") "CLAUDE_PLUGIN_ROOT"))))

;;; ---------------------------------------------------------------------------
;;; Decision mapping
;;;

(defun merged (&rest args)
  (apply #'eikonal.harness.experimental.hook-protocol:make-merged-hook-outcome args))

(test a-pre-tool-outcome-maps-onto-deny-ask-or-delegation
  ;; A deny states its reason, or a generic one when the hook gave none.
  (let ((decision (pre-tool-decision (merged :decision :deny :reason "no") '(:kind :enter))))
    (is (eq :deny (getf decision :kind)))
    (is (equal "no" (getf decision :reason))))
  (let ((decision (pre-tool-decision (merged :decision :deny) '(:kind :enter))))
    (is (equal "blocked by PreToolUse hook" (getf decision :reason))))
  ;; An ask carries its reason when one was stated.
  (let ((decision (pre-tool-decision (merged :decision :ask :reason "sure?") '(:kind :enter))))
    (is (eq :ask (getf decision :kind)))
    (is (equal "sure?" (getf decision :reason))))
  (is (null (getf (pre-tool-decision (merged :decision :ask) '(:kind :enter)) :reason)))
  ;; No objection delegates, keeping the downstream decision identity.
  (let ((downstream (list :kind :enter)))
    (is (eq downstream (pre-tool-decision (merged :decision :none) downstream))))
  ;; An allow is not a veto either: it delegates.
  (is (eq :enter (getf (pre-tool-decision (merged :decision :allow) '(:kind :enter)) :kind))))

(test a-post-tool-denial-blocks-with-feedback-and-context
  (let ((decision (post-tool-decision
                   (merged :decision :deny :reason "bad output"
                           :additional-context '("hint"))
                   '(:kind :accept))))
    (is (eq :block (getf decision :kind)))
    (is (equal "bad output" (getf (aref (getf decision :feedback) 0) :text)))
    (let ((contexts (getf decision :additional-contexts)))
      (is (= 1 (length contexts)))
      (is (equal "hint" (getf (aref (getf (aref contexts 0) :content) 0) :text)))))
  ;; A denial without a reason still states one.
  (let ((decision (post-tool-decision (merged :decision :deny) '(:kind :accept))))
    (is (equal "blocked by PostToolUse hook"
               (getf (aref (getf decision :feedback) 0) :text))))
  ;; Without context the downstream decision is untouched.
  (let ((downstream (list :kind :accept)))
    (is (eq downstream (post-tool-decision (merged :decision :none) downstream))))
  ;; With context, the downstream decision keeps its other members and gains ours first.
  (let ((decision (post-tool-decision
                   (merged :decision :none :additional-context '("mine"))
                   (list :kind :accept :additional-contexts (vector (list :source :downstream))))))
    (is (eq :accept (getf decision :kind)))
    (is (= 2 (length (getf decision :additional-contexts))))
    (is (equal "mine"
               (getf (aref (getf (aref (getf decision :additional-contexts) 0) :content) 0)
                     :text)))))

(test a-pre-step-denial-rejects-and-context-only-rides-on-an-enter
  (is (eq :reject (getf (pre-step-decision (merged :decision :deny) '(:kind :enter)) :kind)))
  ;; Context is not a veto: a downstream reject stays a reject.
  (let ((decision (pre-step-decision (merged :decision :none :additional-context '("c"))
                                     (list :kind :reject))))
    (is (eq :reject (getf decision :kind))))
  ;; On an enter decision the context message is appended after the downstream messages.
  (let* ((downstream (list :kind :enter :messages (vector (list :id "m1"))))
         (decision (pre-step-decision (merged :decision :none :additional-context '("c"))
                                      downstream)))
    (is (eq :enter (getf decision :kind)))
    (is (= 2 (length (getf decision :messages))))
    ;; The downstream messages are kept as given, so a keyword-built one reads by GETF.
    (is (equal "m1" (getf (aref (getf decision :messages) 0) :id)))
    (is (equal "user" (string-downcase
                       (string (getf (aref (getf decision :messages) 1) :role))))))
  ;; No context at all leaves the downstream decision alone.
  (let ((downstream (list :kind :enter :messages (vector))))
    (is (eq downstream (pre-step-decision (merged :decision :none) downstream)))))

(test a-blocking-stop-outcome-supplies-steering-text
  (is (equal "keep going" (stop-steering-text (merged :decision :deny :reason "keep going"))))
  (is (equal "continue: blocked by Stop hook" (stop-steering-text (merged :decision :deny))))
  (is (null (stop-steering-text (merged :decision :none))))
  (is (null (stop-steering-text (merged :decision :allow)))))

;;; ---------------------------------------------------------------------------
;;; Bridge configuration and a point run
;;;

(test config-validation-refuses-a-missing-path-and-a-bad-cap
  (signals error (resolve-claude-config '()))
  (signals error (resolve-claude-config (list :config-path "")))
  (signals error (resolve-claude-config (list :config-path "/x" :default-timeout-ms 0)))
  (signals error (resolve-claude-config (list :config-path "/x" :stderr-summary-max-chars 0)))
  (let ((config (resolve-claude-config (list :config-path "/x" :plugin-root "/p"))))
    (is (equal "/x" (eikonal.harness.experimental.hooks-claude-code::claude-config-config-path config)))
    (is (= 600000 (eikonal.harness.experimental.hooks-claude-code::claude-config-default-timeout-ms config)))
    (is (equal "/p" (eikonal.harness.experimental.hooks-claude-code::claude-config-plugin-root config)))))

(test a-bad-hook-config-warns-and-registers-nothing
  (let ((warnings '())
        (config (resolve-claude-config (list :config-path "/nonexistent/hooks.json"))))
    (is (null (load-hook-config (lambda (message) (push message warnings)) config)))
    (is (= 1 (length warnings)))
    (is (search "could not load hook config" (first warnings)))))

(defclass stub-executor (eikonal.harness.shell.shell:shell-executor)
  ((result :initarg :result :initform nil :accessor stub-result)))

(defmethod eikonal.harness.shell.shell:shell-resolve ((executor stub-executor) request)
  request)

(defmethod eikonal.harness.shell.shell:shell-run ((executor stub-executor) spec)
  (declare (ignore spec))
  (stub-result executor))

(test a-point-runs-through-the-bridge-runner
  (let* ((path (merge-pathnames (format nil "dsh-hooks-cc-~a.json" (random 1000000))
                                (uiop:temporary-directory)))
         (executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 2 :stdout "" :stderr "no"))))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"command\":\"check.sh\"}]}]}" out))
    (let ((parsed (load-hook-config (lambda (message) (declare (ignore message)) nil)
                                    (resolve-claude-config (list :config-path (namestring path))))))
      (is (not (null parsed)))
      (let ((merged (run-claude-point executor parsed
                                      (resolve-claude-config (list :config-path (namestring path)))
                                      "PreToolUse" "Bash" '()
                                      (list :warn nil))))
        ;; The blocking exit is decoded and merged.
        (is (eq :deny (eikonal.harness.experimental.hook-protocol:merged-decision merged)))
        (is (equal "no" (eikonal.harness.experimental.hook-protocol:merged-reason merged))))
      ;; A non-matching subject selects nothing.
      (let ((merged (run-claude-point executor parsed
                                      (resolve-claude-config (list :config-path (namestring path)))
                                      "PreToolUse" "Read" '()
                                      (list :warn nil))))
        (is (eq :none (eikonal.harness.experimental.hook-protocol:merged-decision merged)))))))

;;; ---------------------------------------------------------------------------
;;; Listener registration
;;;

(test registering-the-bridge-installs-the-six-wired-points
  (let* ((path (merge-pathnames (format nil "dsh-hooks-cc-~a.json" (random 1000000))
                                (uiop:temporary-directory)))
         (ctx (cordis:make-context))
         (executor (make-instance 'stub-executor
                                  :ctx ctx
                                  :result (list :exit-code 2 :stdout "" :stderr "no"))))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"command\":\"check.sh\"}]}],\
\"PostToolUse\":[{\"hooks\":[{\"command\":\"after.sh\"}]}],\
\"UserPromptSubmit\":[{\"hooks\":[{\"command\":\"prompt.sh\"}]}],\
\"Stop\":[{\"hooks\":[{\"command\":\"stop.sh\"}]}]}" out))
    (let ((disposers (register-claude-hooks
                      ctx
                      (resolve-claude-config (list :config-path (namestring path)))
                      executor)))
      ;; Four interception points plus the subagent start/end pair.
      (is (= 6 (length disposers)))
      (dolist (disposer disposers) (funcall disposer))
      ;; After disposal only the waterfall's core answers.
      (is (equal (list :kind :enter)
                 (cordis:context-waterfall ctx 'tools/pre-execute
                                           (list :name "Bash" :arguments '() :call-id "c1")
                                           (lambda (exec next)
                                             (declare (ignore exec next))
                                             (list :kind :enter))))))))

(test an-unreadable-config-registers-nothing
  (let ((ctx (cordis:make-context)))
    (is (null (register-claude-hooks
               ctx
               (resolve-claude-config (list :config-path "/nonexistent/hooks.json"))
               (make-instance 'stub-executor :ctx ctx)))))
)
