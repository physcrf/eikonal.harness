;;;; suite.lisp --- matching, decoding, merging

(in-package #:eikonal.harness.experimental.hook-protocol/tests)

(def-suite hook-protocol-suite :description "The shared hook protocol.")

(in-suite hook-protocol-suite)

(test match-all-sentinels-select-everything
  (dolist (matcher (list nil "" "*"))
    (is (matches-matcher matcher "Bash" :claude-code))
    (is (matches-matcher matcher "Bash" :codex)))
  (is (+match-all-p+ nil))
  (is (+match-all-p+ ""))
  (is (+match-all-p+ "*"))
  (is (not (+match-all-p+ "Bash"))))

(test claude-literal-patterns-match-pipe-alternatives
  ;; A word-and-pipe pattern is an exact-match list.
  (is (matches-matcher "Bash|Read" "Bash" :claude-code))
  (is (matches-matcher "Bash|Read" "Read" :claude-code))
  (is (not (matches-matcher "Bash|Read" "BashExtra" :claude-code)))
  ;; Codex treats the same pattern as an unanchored regex.
  (is (matches-matcher "Bash|Read" "BashExtra" :codex)))

(test regex-patterns-are-unanchored-and-invalid-ones-are-contained
  (is (matches-matcher "Edit.*" "EditNotebook" :claude-code))
  (is (matches-matcher "^Bash$" "Bash" :codex))
  (is (not (matches-matcher "^Bash$" "BashTool" :codex)))
  ;; An invalid regex is a non-match, never a signal.
  (is (not (matches-matcher "[" "anything" :codex)))
  (is (not (matches-matcher "[" "anything" :claude-code))))

(test a-matcher-diagnostic-names-an-invalid-pattern
  (is (null (matcher-diagnostic nil :codex)))
  (is (null (matcher-diagnostic "Bash|Read" :claude-code)))
  (is (null (matcher-diagnostic "Edit.*" :codex)))
  (let ((diagnostic (matcher-diagnostic "[" :codex)))
    (is (stringp diagnostic))
    (is (search "invalid codex regex matcher" diagnostic))))

(test selecting-groups-keeps-only-matching-grouped-hooks
  (let ((match-all (make-matcher-group :matcher nil
                                       :hooks (list (make-command-hook :command "a"))))
        (bash (make-matcher-group :matcher "Bash"
                                  :hooks (list (make-command-hook :command "b"))))
        (empty (make-matcher-group :matcher "Bash" :hooks '())))
    (let ((selected (select-hook-groups (list match-all bash empty) "Read" :claude-code)))
      ;; Only the match-all group selects Read; the empty group has no hooks.
      (is (= 1 (length selected)))
      (is (eq match-all (first selected))))
    ;; A matching group is retained with its own reference.
    (let ((selected (select-hook-groups (list match-all bash empty) "Bash" :claude-code)))
      (is (= 2 (length selected)))
      (is (eq bash (second selected))))
    (is (null (select-hook-groups nil "Bash" :codex)))))

(test a-clean-exit-with-structured-stdout-decodes-its-fields
  (let ((output (parse-hook-output
                 0
                 "{\"continue\":false,\"stopReason\":\"stop here\",\"systemMessage\":\"careful\",\
\"decision\":\"block\",\"reason\":\"top\",\
\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\
\"permissionDecisionReason\":\"no\",\"additionalContext\":\"ctx\",\"updatedInput\":{\"a\":1}}}"
                 ""
                 "PreToolUse")))
    (is (eq :false (hook-output-continue output)))
    (is (equal "stop here" (hook-output-stop-reason output)))
    (is (equal "careful" (hook-output-system-message output)))
    ;; The permission decision overrides the legacy top-level one, as do its reasons.
    (is (eq :deny (hook-output-decision output)))
    (is (equal "no" (hook-output-reason output)))
    (is (equal "ctx" (hook-output-additional-context output)))
    (is (equal 1 (eikonal.harness.util.json:json-object-field (hook-output-updated-input output) "a")))
    (is (equal "PreToolUse" (hook-output-hook-event-name output)))))

(test a-mismatched-hook-event-discards-its-scoped-fields
  (let ((output (parse-hook-output
                 0
                 "{\"decision\":\"approve\",\"hookSpecificOutput\":{\"hookEventName\":\"Stop\",\
\"permissionDecision\":\"deny\",\"additionalContext\":\"wrong\"}}"
                 ""
                 "PreToolUse")))
    ;; The discriminator is recorded, but nothing event-scoped took effect.
    (is (equal "Stop" (hook-output-hook-event-name output)))
    (is (eq :approve (hook-output-decision output)))
    (is (null (hook-output-additional-context output)))))

(test exit-two-blocks-with-stderr-as-the-reason
  (let ((output (parse-hook-output 2 "whatever" "  not allowed  ")))
    (is (eq :block (hook-output-decision output)))
    (is (equal "not allowed" (hook-output-reason output)))
    (is (equal "not allowed" (hook-output-stderr output)))))

(test malformed-or-plain-stdout-stays-plain
  ;; Malformed JSON on a clean exit adds no fields.
  (let ((output (parse-hook-output 0 "{not json" "")))
    (is (null (hook-output-decision output)))
    (is (equal "{not json" (hook-output-stdout output))))
  ;; Plain stdout is preserved verbatim.
  (let ((output (parse-hook-output 0 "plain text" "")))
    (is (equal "plain text" (hook-output-stdout output))))
  ;; A non-zero, non-blocking exit neither blocks nor parses.
  (let ((output (parse-hook-output 1 "{\"decision\":\"block\"}" "boom")))
    (is (null (hook-output-decision output)))
    (is (equal "boom" (hook-output-stderr output)))))

(test invalid-out-of-band-decisions-are-ignored
  ;; `deny' at the top level is invalid and must not become a blocking decision.
  (let ((output (parse-hook-output 0 "{\"decision\":\"deny\",\"reason\":\"r\"}" "")))
    (is (null (hook-output-decision output)))
    (is (equal "r" (hook-output-reason output))))
  ;; `approve' at the top level is valid.
  (is (eq :approve (hook-output-decision (parse-hook-output 0 "{\"decision\":\"approve\"}" "")))))

(defun output (&rest args)
  (apply #'make-hook-output args))

(test merging-follows-deny-ask-allow-precedence
  (let ((merged (merge-hook-outputs (list (output :decision :allow)
                                          (output :decision :ask :reason "confirm")
                                          (output :decision :deny :reason "forbidden")))))
    (is (eq :deny (merged-decision merged)))
    ;; Only the winning rank's reasons join.
    (is (equal "forbidden" (merged-reason merged)))
    (is (null (merged-stop merged))))
  (let ((merged (merge-hook-outputs (list (output :decision :ask :reason "a")
                                          (output :decision :ask :reason "b")))))
    (is (eq :ask (merged-decision merged)))
    (is (equal "a

b" (merged-reason merged))))
  (let ((merged (merge-hook-outputs (list (output :decision :approve)))))
    (is (eq :allow (merged-decision merged))))
  ;; No decision at all is the neutral outcome.
  (is (eq :none (merged-decision (merge-hook-outputs '())))))

(test the-first-stop-wins-and-context-accumulates-in-order
  (let ((merged (merge-hook-outputs
                 (list (output :continue :false :stop-reason "first" :additional-context "one")
                       (output :continue :false :stop-reason "second" :additional-context "two"
                               :system-message "warn")))))
    (is (merged-stop merged))
    (is (equal "first" (merged-stop-reason merged)))
    (is (equal '("one" "two") (merged-additional-context merged)))
    (is (equal '("warn") (merged-system-messages merged))))
  ;; Empty context strings are not accumulated.
  (let ((merged (merge-hook-outputs (list (output :additional-context "" :system-message "")))))
    (is (null (merged-additional-context merged)))
    (is (null (merged-system-messages merged)))))

(test a-stderr-summary-is-collapsed-and-bounded
  (is (equal "boom here" (summarize-stderr "  boom   here  ")))
  (is (equal "a b" (summarize-stderr (format nil "a~%~8tb"))))
  (let ((summary (summarize-stderr "abcdefghij" 4)))
    (is (equal "abcd" summary))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'hook-protocol-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness hook protocol Common Lisp port~%"
            passed)
    (unless passed
      (error "The hook protocol test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; Running a hook
;;;

(defclass stub-executor (eikonal.harness.shell.shell:shell-executor)
  ((requests :initform '() :accessor stub-requests)
   (result :initarg :result :initform nil :accessor stub-result)
   (error :initarg :error :initform nil :accessor stub-error)))

(defmethod eikonal.harness.shell.shell:shell-resolve ((executor stub-executor) request)
  (push request (stub-requests executor))
  request)

(defmethod eikonal.harness.shell.shell:shell-run ((executor stub-executor) spec)
  (declare (ignore spec))
  (let ((error (stub-error executor)))
    (when error (error error))
    (stub-result executor)))

(defun clock (&rest times)
  "A millisecond clock answering TIMES in order, then repeating the last."
  (let ((remaining (copy-list times)))
    (lambda ()
      (if (rest remaining)
          (pop remaining)
          (first remaining)))))

(defun hook-options (&rest args)
  (list :payload (getf args :payload)
        :env (getf args :env)
        :cwd (getf args :cwd)
        :signal nil
        :trailing-newline (getf args :trailing-newline)
        :default-timeout-ms (or (getf args :default-timeout-ms) 600000)
        :expected-event-name (getf args :expected-event-name)))

(test a-hook-runs-with-its-own-timeout-and-decodes-the-outcome
  (let* ((executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 0
                                                :stdout "{\"continue\":false}"
                                                :stderr "")))
         (hook (make-command-hook :command "check.sh" :timeout-sec 5))
         (result (run-hook executor hook
                           (hook-options :payload (list :tool "Bash")
                                         :env (list "CLAUDE_PROJECT_DIR" "/p")
                                         :cwd "/work"
                                         :trailing-newline t)
                           (clock 100 150)))
         (request (first (stub-requests executor))))
    ;; The per-hook timeout wins over the default and is converted to ms.
    (is (= 5000 (getf request :timeout-ms)))
    (is (equal "check.sh" (getf request :command)))
    (is (equal "/work" (getf request :workdir)))
    (is (equal "/p" (getf (getf request :env) "CLAUDE_PROJECT_DIR")))
    ;; The payload is JSON with a trailing newline on request.
    (is (search "\"tool\":\"Bash\"" (getf request :stdin)))
    (is (char= #\Newline (char (getf request :stdin) (1- (length (getf request :stdin))))))
    (is (eq :false (hook-output-continue (run-hook-result-output result))))
    (is (= 50 (run-hook-result-duration-ms result)))))

(test without-a-hook-timeout-the-default-applies
  (let* ((executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 0 :stdout "" :stderr "")))
         (result (run-hook executor (make-command-hook :command "x")
                           (hook-options :payload '() :default-timeout-ms 120000
                                         :trailing-newline nil)
                           (clock 0 1))))
    (is (= 120000 (getf (first (stub-requests executor)) :timeout-ms)))
    ;; No trailing newline when the dialect does not frame it that way.
    (is (not (search (string #\Newline)
                     (getf (first (stub-requests executor)) :stdin))))
    (is (= 1 (run-hook-result-duration-ms result)))))

(test a-blocking-exit-decodes-through-the-codec
  (let* ((executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 2 :stdout "" :stderr " blocked ")))
         (result (run-hook executor (make-command-hook :command "x")
                           (hook-options :payload '() :trailing-newline nil)
                           (clock 0 0))))
    (is (eq :block (hook-output-decision (run-hook-result-output result))))
    (is (equal "blocked" (hook-output-reason (run-hook-result-output result))))))

(test a-hook-that-cannot-run-is-a-non-blocking-error
  (let* ((executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :error (make-condition 'simple-error
                                                         :format-control "no such workdir")))
         (result (run-hook executor (make-command-hook :command "x")
                           (hook-options :payload '() :trailing-newline nil)
                           (clock 0 7)))
         (output (run-hook-result-output result)))
    (is (null (hook-output-decision output)))
    (is (null (hook-output-exit-code output)))
    (is (search "no such workdir" (hook-output-stderr output)))
    (is (= 7 (run-hook-result-duration-ms result)))))

;;; ---------------------------------------------------------------------------
;;; Running one hook point
;;;

(defun point-executor (&rest results)
  "An executor answering RESULTS in order."
  (let ((remaining (copy-list results)))
    (make-instance 'stub-executor
                   :ctx (cordis:make-context)
                   :result (first results)
                   :result-fn (lambda () (if (rest remaining) (pop remaining) (first remaining))))))

(defclass result-fn-executor (stub-executor)
  ((result-fn :initarg :result-fn :initform nil :accessor result-fn)))

(defmethod eikonal.harness.shell.shell:shell-run ((executor result-fn-executor) spec)
  (declare (ignore spec))
  (funcall (result-fn executor)))

(defun point-options (&rest args)
  (append (list :executor (getf args :executor)
                :now (or (getf args :now) (lambda () 0))
                :default-timeout-ms 600000
                :trailing-newline nil
                :signal nil
                :handler-id (lambda (point) (format nil "id-~a" point))
                :workdir (getf args :workdir))
          (when (getf args :session) (list :session (getf args :session)))
          (when (getf args :turn) (list :turn (getf args :turn)))
          (when (getf args :plain-stdout-as-context) (list :plain-stdout-as-context t))
          (when (getf args :warn) (list :warn (getf args :warn)))
          (when (getf args :project-dir) (list :project-dir (getf args :project-dir)))))

(test a-point-with-no-selected-group-is-the-neutral-outcome
  (let ((merged (run-hook-point (list (make-matcher-group :matcher "Bash"
                                                          :hooks (list (make-command-hook :command "x"))))
                                "PreToolUse" "Read" :claude-code '()
                                (point-options :executor (point-executor)))))
    (is (eq :none (merged-decision merged)))))

(test a-point-runs-every-selected-hook-and-folds-them
  (let* ((executor (make-instance 'result-fn-executor
                                  :ctx (cordis:make-context)
                                  :result-fn (let ((remaining (list (list :exit-code 0
                                                                          :stdout "{\"decision\":\"allow\"}"
                                                                          :stderr "")
                                                                    (list :exit-code 2
                                                                          :stdout ""
                                                                          :stderr "no"))))
                                                (lambda ()
                                                  (if (rest remaining) (pop remaining) (first remaining))))))
         (groups (list (make-matcher-group :matcher "Bash"
                                           :hooks (list (make-command-hook :command "a")
                                                        (make-command-hook :command "b")))))
         (merged (run-hook-point groups "PreToolUse" "Bash" :claude-code '()
                                 (point-options :executor executor :workdir "/w"))))
    ;; Two hooks ran: an allow then a blocking exit; deny wins.
    (is (eq :deny (merged-decision merged)))
    (is (equal "no" (merged-reason merged)))))

(test clean-plain-stdout-becomes-context-only-when-asked
  (let* ((executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 0 :stdout "plain prose" :stderr "")))
         (groups (list (make-matcher-group :matcher nil
                                           :hooks (list (make-command-hook :command "a"))))))
    (let ((merged (run-hook-point groups "SessionStart" "" :codex '()
                                  (point-options :executor executor :plain-stdout-as-context t))))
      (is (equal '("plain prose") (merged-additional-context merged))))
    ;; Without the option the stdout stays plain, contributing no context.
    (let ((merged (run-hook-point groups "SessionStart" "" :codex '()
                                  (point-options :executor executor))))
      (is (null (merged-additional-context merged))))))

(test a-requested-input-rewrite-warns-and-is-ignored
  (let* ((warnings '())
         (executor (make-instance 'stub-executor
                                  :ctx (cordis:make-context)
                                  :result (list :exit-code 0
                                                :stdout "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":{\"a\":1}}}"
                                                :stderr "")))
         (groups (list (make-matcher-group :matcher nil
                                           :hooks (list (make-command-hook :command "a"))))))
    (run-hook-point groups "PreToolUse" "" :claude-code '()
                    (point-options :executor executor
                                   :warn (lambda (message) (push message warnings))))
    (is (= 1 (length warnings)))
    (is (search "updatedInput" (first warnings)))))
