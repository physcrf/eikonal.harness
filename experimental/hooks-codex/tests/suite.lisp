;;;; suite.lisp --- Codex hook config parsing

(in-package #:eikonal.harness.experimental.hooks-codex/tests)

(def-suite hooks-codex-suite :description "Codex's hook config.")

(in-suite hooks-codex-suite)

(defun json (text)
  (eikonal.harness.util.json:json-parse text))

(defun group (parsed event &optional (index 0))
  (nth index (codex-hooks-for-event (parsed-codex-config-config parsed) event)))

(test a-bare-event-map-parses-into-groups
  (let ((parsed (parse-codex-config
                 (json "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"command\":\"check.sh\",\"timeout\":5}]}]}"))))
    (let ((groups (codex-hooks-for-event (parsed-codex-config-config parsed) "PreToolUse")))
      (is (= 1 (length groups)))
      (is (equal "Bash" (matcher-group-matcher (first groups))))
      (let ((hook (first (matcher-group-hooks (first groups)))))
        (is (equal "check.sh" (command-hook-command hook)))
        (is (= 5 (command-hook-timeout-sec hook)))))))

(test a-wrapped-config-is-accepted-and-the-timeoutSec-alias-works
  (let ((parsed (parse-codex-config
                 (json "{\"hooks\":{\"PostToolUse\":[{\"hooks\":[{\"command\":\"x\",\"timeoutSec\":2}]}]}}"))))
    (let ((hook (first (matcher-group-hooks (group parsed "PostToolUse")))))
      (is (= 2 (command-hook-timeout-sec hook))))
    ;; A group without a matcher is match-all.
    (is (null (matcher-group-matcher (group parsed "PostToolUse"))))))

(test no-substitution-is-applied
  (let ((parsed (parse-codex-config
                 (json "{\"SessionStart\":[{\"hooks\":[{\"command\":\"${CLAUDE_PLUGIN_ROOT}/x.sh\"}]}]}"))))
    ;; Codex leaves the token verbatim, unlike Claude Code.
    (is (equal "${CLAUDE_PLUGIN_ROOT}/x.sh"
               (command-hook-command (first (matcher-group-hooks (group parsed "SessionStart"))))))))

(test unsupported-and-async-hooks-are-skipped-with-reasons
  (let ((parsed (parse-codex-config
                 (json "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[\
{\"type\":\"http\",\"url\":\"x\"},{\"command\":\"a.sh\",\"async\":true},{\"command\":\"b.sh\"}]}]}"))))
    (is (= 1 (length (matcher-group-hooks (group parsed "PreToolUse")))))
    (let ((skipped (parsed-codex-config-skipped parsed)))
      (is (= 2 (length skipped)))
      (is (equal "PreToolUse" (skipped-codex-hook-event (first skipped))))
      (is (search "unsupported" (skipped-codex-hook-reason (first skipped))))
      (is (equal "async hook" (skipped-codex-hook-reason (second skipped)))))))

(test malformed-entries-and-unknown-events-are-ignored
  (let ((parsed (parse-codex-config
                 (json "{\"PreToolUse\":[{\"hooks\":\"nope\"},{\"hooks\":[{\"command\":1}]}],\
\"SubagentStart\":[{\"hooks\":[{\"command\":\"x\"}]}]}"))))
    ;; Codex has no SubagentStart hook point, and the malformed entries are dropped.
    (is (null (codex-hooks-for-event (parsed-codex-config-config parsed) "PreToolUse")))
    (is (null (codex-hooks-for-event (parsed-codex-config-config parsed) "SubagentStart")))
    (is (null (parsed-codex-config-skipped parsed))))
  (is (null (codex-hooks-for-event (parsed-codex-config-config
                                    (parse-codex-config (json "null")))
                                   "PreToolUse"))))

(test matchers-are-discarded-for-events-with-no-subject
  (let ((parsed (parse-codex-config
                 (json "{\"UserPromptSubmit\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"a\"}]}],\
\"Stop\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"b\"}]}]}"))))
    (is (null (matcher-group-matcher (group parsed "UserPromptSubmit"))))
    (is (null (matcher-group-matcher (group parsed "Stop"))))))

(test an-invalid-regex-matcher-rejects-the-config
  (signals invalid-matcher-error
    (parse-codex-config
     (json "{\"PreToolUse\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"a\"}]}]}")))
  (handler-case
      (progn (parse-codex-config
              (json "{\"PreToolUse\":[{\"matcher\":\"[bad\",\"hooks\":[{\"command\":\"a\"}]}]}"))
             (is nil "the config should have been refused"))
    (invalid-matcher-error (condition)
      (is (equal "PreToolUse" (invalid-matcher-error-event condition))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'hooks-codex-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Codex hook bridge Common Lisp port~%"
            passed)
    (unless passed
      (error "The Codex hook bridge test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; Payloads
;;;

(test every-payload-carries-the-codex-identity-and-model
  (dolist (payload (list (session-start-payload "s1" "gpt-5" "startup")
                         (prompt-payload "s1" "gpt-5" 3 (vector))
                         (pre-tool-payload "s1" "gpt-5" 3 "Bash" '() "c1")
                         (post-tool-payload "s1" "gpt-5" 3 "Bash" '() "c1" (vector))
                         (stop-payload "s1" "gpt-5" 3)))
    (is (equal "s1" (json-object-field payload "session_id")))
    ;; Codex sends null where Claude Code sends an empty string.
    (is (null (json-object-field payload "transcript_path")))
    (is (equal "gpt-5" (json-object-field payload "model")))
    (is (equal "default" (json-object-field payload "permission_mode")))))

(test turn-scoped-payloads-carry-the-turn-id-and-others-do-not
  ;; SessionStart has no turn id.
  (is (null (json-object-field (session-start-payload "s1" "m" "startup") "turn_id")))
  ;; The turn-scoped events state it as a string.
  (is (equal "3" (json-object-field (prompt-payload "s1" "m" 3 (vector)) "turn_id")))
  (is (equal "0" (json-object-field (stop-payload "s1" "m" nil) "turn_id"))))

(test a-tool-payload-keeps-the-shell-command-shape
  (let ((payload (pre-tool-payload "s1" "m" 1 "Bash"
                                   (list "text" "ls -la" "command" "ls -la") "c1")))
    (is (equal "Bash" (json-object-field payload "tool_name")))
    (is (equal "c1" (json-object-field payload "tool_use_id")))
    (is (equal "ls -la"
               (json-object-field (json-object-field payload "tool_input") "command"))))
  ;; A call without a command argument states the empty string, not the whole input.
  (let ((payload (pre-tool-payload "s1" "m" 1 "Read" (list "path" "/x") "c2")))
    (is (equal "" (json-object-field (json-object-field payload "tool_input") "command"))))
  ;; The post payload flattens text blocks into its response.
  (let ((payload (post-tool-payload "s1" "m" 1 "Bash" '() "c1"
                                    (vector (list :type :text :text "done")
                                            (list :type :image :data "x")))))
    (is (equal "done" (json-object-field payload "tool_response")))))

(test prompt-and-stop-payloads-state-their-own-fields
  (let ((payload (prompt-payload "s1" "m" 2
                                 (vector (list :type :text :text "one")
                                         (list :type :text :text "two")))))
    (is (equal "onetwo" (json-object-field payload "prompt"))))
  (let ((payload (stop-payload "s1" "m" 4)))
    (is (eq nil (json-object-field payload "stop_hook_active")))
    (is (null (json-object-field payload "last_assistant_message"))))
  (let ((payload (session-start-payload "s1" "m" "resume")))
    (is (equal "resume" (json-object-field payload "source")))))

(test handler-ids-name-the-dialect-and-point
  (let ((first (next-handler-id "PreToolUse"))
        (second (next-handler-id "PreToolUse")))
    (is (equal 0 (search "codex:PreToolUse:" first)))
    (is (not (equal first second)))))

;;; ---------------------------------------------------------------------------
;;; Decision mapping
;;;

(defun merged (&rest args)
  (apply #'eikonal.harness.experimental.hook-protocol:make-merged-hook-outcome args))

(test a-pre-tool-denial-blocks-and-everything-else-delegates
  (let ((decision (pre-tool-decision (merged :decision :deny :reason "no") '(:kind :enter))))
    (is (eq :deny (getf decision :kind)))
    (is (equal "no" (getf decision :reason))))
  (let ((decision (pre-tool-decision (merged :decision :deny) '(:kind :enter))))
    (is (equal "blocked by PreToolUse hook" (getf decision :reason))))
  ;; Codex honors no ask: it delegates like any non-denial.
  (let ((downstream (list :kind :enter)))
    (is (eq downstream (pre-tool-decision (merged :decision :ask :reason "sure?") downstream)))
    (is (eq downstream (pre-tool-decision (merged :decision :allow) downstream)))))

(test a-post-tool-denial-blocks-with-feedback-and-context
  (let ((decision (post-tool-decision
                   (merged :decision :deny :reason "bad" :additional-context '("hint"))
                   '(:kind :accept))))
    (is (eq :block (getf decision :kind)))
    (is (equal "bad" (getf (aref (getf decision :feedback) 0) :text)))
    (is (= 1 (length (getf decision :additional-contexts)))))
  (let ((decision (post-tool-decision (merged :decision :none :additional-context '("mine"))
                                      (list :kind :accept
                                            :additional-contexts (vector (list :kind :downstream))))))
    ;; Codex prepends its context to a downstream decision's contexts.
    (is (eq :accept (getf decision :kind)))
    (is (= 2 (length (getf decision :additional-contexts))))
    (is (eq :downstream (getf (aref (getf decision :additional-contexts) 1) :kind))))
  (let ((downstream (list :kind :accept)))
    (is (eq downstream (post-tool-decision (merged :decision :none) downstream)))))

(test a-pre-step-denial-rejects-and-context-rides-on-an-enter
  (is (eq :reject (getf (pre-step-decision (merged :decision :deny) '(:kind :enter)) :kind)))
  (let ((decision (pre-step-decision (merged :decision :none :additional-context '("c"))
                                     (list :kind :reject))))
    (is (eq :reject (getf decision :kind))))
  (let* ((downstream (list :kind :enter :messages (vector (list :id "m1"))))
         (decision (pre-step-decision (merged :decision :none :additional-context '("c"))
                                      downstream)))
    (is (= 2 (length (getf decision :messages))))
    (is (equal "m1" (getf (aref (getf decision :messages) 0) :id)))
    (is (eq :user (getf (aref (getf decision :messages) 1) :role))))
  (let ((downstream (list :kind :enter :messages (vector))))
    (is (eq downstream (pre-step-decision (merged :decision :none) downstream)))))

(test a-blocking-stop-outcome-supplies-steering-text
  (is (equal "again" (stop-steering-text (merged :decision :deny :reason "again"))))
  (is (equal "continue: blocked by Stop hook" (stop-steering-text (merged :decision :deny))))
  (is (null (stop-steering-text (merged :decision :none)))))

;;; ---------------------------------------------------------------------------
;;; Bridge configuration and a point run
;;;

(defclass stub-executor (eikonal.harness.shell.shell:shell-executor)
  ((result :initarg :result :initform nil :accessor stub-result)))

(defmethod eikonal.harness.shell.shell:shell-resolve ((executor stub-executor) request)
  request)

(defmethod eikonal.harness.shell.shell:shell-run ((executor stub-executor) spec)
  (declare (ignore spec))
  (stub-result executor))

(test codex-config-validation-and-defaults
  (signals error (resolve-codex-config '()))
  (signals error (resolve-codex-config (list :config-path "/x" :default-timeout-ms 0)))
  (signals error (resolve-codex-config (list :config-path "/x" :stderr-summary-max-chars 0)))
  (let ((config (resolve-codex-config (list :config-path "/x" :model "gpt-5"))))
    (is (equal "/x" (eikonal.harness.experimental.hooks-codex::codex-config-config-path config)))
    (is (equal "gpt-5" (eikonal.harness.experimental.hooks-codex::codex-config-model config)))
    ;; An omitted model is the empty string, as the original's `?? ""'.
    (is (equal "" (eikonal.harness.experimental.hooks-codex::codex-config-model
                   (resolve-codex-config (list :config-path "/x")))))))

(test a-bad-codex-hook-config-warns-and-registers-nothing
  (let ((warnings '())
        (config (resolve-codex-config (list :config-path "/nonexistent/hooks.json"))))
    (is (null (load-codex-config (lambda (message) (push message warnings)) config)))
    (is (search "could not load hook config" (first warnings)))))

(test skipped-codex-hooks-are-reported-at-load
  (let* ((path (merge-pathnames (format nil "dsh-hooks-codex-~a.json" (random 1000000))
                                (uiop:temporary-directory)))
         (warnings '()))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string "{\"PreToolUse\":[{\"hooks\":[{\"type\":\"http\"}]}]}" out))
    (let ((config (resolve-codex-config (list :config-path (namestring path)))))
      (load-codex-config (lambda (message) (push message warnings)) config)
      (is (= 1 (length warnings)))
      (is (search "unsupported" (first warnings)))
      (is (search "PreToolUse" (first warnings))))))

(test a-codex-point-runs-with-plain-stdout-as-context
  (let* ((path (merge-pathnames (format nil "dsh-hooks-codex-~a.json" (random 1000000))
                                (uiop:temporary-directory)))
         (executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 0
                                                :stdout "plain prose"
                                                :stderr ""))))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string "{\"SessionStart\":[{\"hooks\":[{\"command\":\"start.sh\"}]}]}" out))
    (let ((config (resolve-codex-config (list :config-path (namestring path)))))
      (let ((parsed (load-codex-config (lambda (message) (declare (ignore message)) nil) config)))
        (is (not (null parsed)))
        ;; Codex renders clean plain stdout as context.
        (let ((merged (run-codex-point executor parsed config "SessionStart" "" '()
                                       (list :plain-stdout-as-context t))))
          (is (equal '("plain prose")
                     (eikonal.harness.experimental.hook-protocol:merged-additional-context merged))))
        ;; A non-selected subject runs nothing.
        (let ((merged (run-codex-point executor parsed config "PreToolUse" "Bash" '() '())))
          (is (eq :none (eikonal.harness.experimental.hook-protocol:merged-decision merged))))))))

;;; ---------------------------------------------------------------------------
;;; Listener registration
;;;

(test registering-the-codex-bridge-installs-five-points
  (let* ((path (merge-pathnames (format nil "dsh-hooks-codex-~a.json" (random 1000000))
                                (uiop:temporary-directory)))
         (ctx (cordis:make-context))
         (executor (make-instance 'stub-executor
                                  :ctx ctx
                                  :result (list :exit-code 0 :stdout "" :stderr ""))))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string "{\"PreToolUse\":[{\"hooks\":[{\"command\":\"a\"}]}],\
\"PostToolUse\":[{\"hooks\":[{\"command\":\"b\"}]}],\
\"UserPromptSubmit\":[{\"hooks\":[{\"command\":\"c\"}]}],\
\"Stop\":[{\"hooks\":[{\"command\":\"d\"}]}],\
\"SessionStart\":[{\"hooks\":[{\"command\":\"e\"}]}]}" out))
    (let ((disposers (register-codex-hooks
                      ctx
                      (resolve-codex-config (list :config-path (namestring path)))
                      executor)))
      (is (= 5 (length disposers)))
      (dolist (disposer disposers) (funcall disposer))
      ;; After disposal only the waterfall's core answers a pre-tool call.
      (is (equal (list :kind :enter)
                 (cordis:context-waterfall ctx 'tools/pre-execute
                                           (list :name "Bash" :arguments '() :call-id "c1")
                                           (lambda (exec next)
                                             (declare (ignore exec next))
                                             (list :kind :enter))))))))

(test an-unreadable-codex-config-registers-nothing
  (let ((ctx (cordis:make-context)))
    (is (null (register-codex-hooks
               ctx
               (resolve-codex-config (list :config-path "/nonexistent/hooks.json"))
               (make-instance 'stub-executor :ctx ctx))))))
