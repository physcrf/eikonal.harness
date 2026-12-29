;;;; tool.lisp --- the definition, its argument checks, and the foreground call
;;;;
;;;; Port of the `bash tool' describe block of `shell/tool-bash/tests/tools.spec.ts'.
;;;; The foreground cases drive the REAL bash executor, so the port's header note
;;;; about `/dev/ptmx' does not apply — `bash -c' needs no pty.
;;;;
;;;; Two upstream blocks are not ported, and they are recorded here rather than
;;;; silently dropped:
;;;;   - the `background execution through the job runtime' cases that drive the
;;;;     REAL `job_output' and `job_kill' tools (`run_in_background acks with the
;;;;     job id …', `a running background job is killable …', `a self-signal
;;;;     background exit …', `a background job started by an agent …').  Those two
;;;;     tools belong to `@deepseek-ai/dsh-tool-jobs', which is not ported, so there
;;;;     is no controller in this image to read or stop a job through.  The three
;;;;     cases of the block that need no such tool ARE ported: the pre-aborted
;;;;     call, the preflight-refusal case, and the `enableRunInBackground: false'
;;;;     case live in the `enableRunInBackground' and pre-abort cases below, and the
;;;;     generic-task adaptation itself is covered by `background.lisp'.
;;;;   - the whole of `shell/tool-bash/tests/integration.spec.ts', which drives the
;;;;     tool through `@deepseek-ai/dsh-agent-loop' with a scripted model.  The loop
;;;;     and the `tool-jobs' notice path it exercises are separate unported
;;;;     packages; every fact it asserts about THIS tool — the DSH_* environment,
;;;;     the foreground result text, the background acknowledgement — is covered
;;;;     by the recording and foreground cases here.

(in-package #:eikonal.harness.native.tool-bash/tests)

(in-suite tool-bash-suite)
(defun mount-native-executor (ctx)
  "Select native execution through the native service, as the tree's row does."
  (host:context-mount-bundle ctx (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (host:context-get
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+))) :provide nil))


(defun keys-of (plist)
  "The wire keys of PLIST, as strings."
  (loop for (key) on plist by #'cddr collect key))

;;; ---------------------------------------------------------------------------
;;; Foreground execution
;;; ---------------------------------------------------------------------------

(test returns-stdout-for-a-successful-command
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "echo hello" "description" "test command"))))
    (is (null (getf result :is-error)))
    (let ((value (getf result :value)))
      (is (equal "foreground" (json-object-field value "kind")))
      (is (eql 0 (json-object-field value "exitCode")))
      (is (eq 'null (json-object-field value "signal")))
      (is (null (json-object-field value "timedOut")))
      (is (null (json-object-field value "aborted")))
      (is (equal (format nil "hello~%")
                 (json-object-field (json-object-field value "stdout") "text")))
      (is (equal ""
                 (json-object-field (json-object-field value "stderr") "text"))))
    (is (equal (format nil "hello~%") (text result)))))

(test reports-no-output-for-silent-commands
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "true" "description" "test command"))))
    (is (equal "(no output)" (text result)))))

(test marks-stderr-sections
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "echo out; echo err >&2"
                                        "description" "test command"))))
    (is (equal (format nil "out~%[stderr]~%err~%") (text result)))
    (is (null (getf result :is-error)))))

(test reports-non-zero-exits-without-is-error
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "echo failing; exit 3"
                                        "description" "test command"))))
    (is (null (getf result :is-error)))
    (is (equal (format nil "failing~%[exit code: 3]") (text result)))))

(test reports-timeout-kills-with-both-markers-timeout-first
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "sleep 60" "description" "test command"
                                        "timeoutMs" 100))))
    (is (null (getf result :is-error)))
    (is (equal (format nil "(no output)~%[timed out after 100ms]~%[killed by signal: SIGTERM]")
               (text result)))))

(test reports-a-timeout-even-when-the-command-traps-the-signal-and-exits-zero
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "trap \"exit 0\" TERM; sleep 60"
                                        "description" "test command" "timeoutMs" 100))))
    (is (null (getf result :is-error)))
    (is (search "[timed out after 100ms]" (text result)))
    (is (not (search "[exit code:" (text result))))))

(test reports-truncation-with-the-spill-path
  (let* ((spill (make-scratch-dir "dsh-tool-bash-spill-"))
         (ctx (boot :spill-dir spill
                    :executor-config (list :max-output-bytes 100 :grace-ms 200)))
         (result (call ctx "bash"
                       (list "command" "for i in $(seq 1 100); do printf \"line-%04d\\n\" $i; done"
                             "description" "test command"))))
    (is (search "[output truncated; full output: " (text result)))
    (is (search "line-0100" (text result)))))

(test honors-workdir
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "pwd" "description" "test command"
                                        "workdir" "/tmp"))))
    (is (search "/tmp" (text result)))))

(test surfaces-spawn-failures-as-is-error
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "true" "description" "test command"
                                        "workdir" "/nonexistent-dsh"))))
    (is (eq t (getf result :is-error)))
    ;; The port's local provider refuses a bad directory synchronously at launch
    ;; rather than reporting Node's `ENOENT'; the failure text is that refusal.
    (is (plusp (length (text result))))))

(test surfaces-foreground-aborts-as-the-structured-tool-aborted-error
  (let* ((ctx (setup))
         (controller (make-abort-signal))
         (box-thread (multiple-value-list
                      (run-async (lambda ()
                                   (call ctx "bash"
                                         (list "command" "sleep 60" "description" "test command")
                                         :signal controller))))))
    ;; The call blocks in the real process; aborting the caller's signal is what
    ;; kills it and makes the pipeline report the canonical ABORTED outcome.
    (sleep 0.3)
    (abort-signal-abort controller)
    (multiple-value-bind (result condition) (await-async (first box-thread) (second box-thread))
      (declare (ignore condition))
      (is (eq t (getf result :is-error)))
      (is (equal "tool call aborted" (getf (getf result :error) :message)))
      (is (equal (list :name "AbortError" :code +tool-aborted+)
                 (getf (getf result :error) :info))))))

;;; ---------------------------------------------------------------------------
;;; Argument validation
;;; ---------------------------------------------------------------------------

(test rejects-schema-invalid-args
  (let ((ctx (setup)))
    (dolist (case (list (list +empty-object+ "missing required property \"command\"")
                        (list (list "command" 42 "description" "d") "\"command\" must be a string")
                        (list (list "command" "x") "missing required property \"description\"")
                        (list (list "command" "x" "description" 7) "\"description\" must be a string")
                        (list (list "command" "x" "description" "d" "timeoutMs" "soon")
                              "\"timeoutMs\" must be a number")
                        (list (list "command" "x" "description" "d" "workdir" 7)
                              "\"workdir\" must be a string")
                        (list (list "command" "x" "description" "d" "run_in_background" "yes")
                              "\"run_in_background\" must be a boolean")))
      (let ((result (call ctx "bash" (first case))))
        (is (eq t (getf result :is-error)))
        (is (search (second case) (text result)))))))

(test rejects-value-invalid-args
  (let ((ctx (setup)))
    (dolist (case (list (list (list "command" "  " "description" "d") "invalid command")
                        (list (list "command" "x" "description" "   ") "invalid description")
                        (list (list "command" "x" "description" "d" "timeoutMs" -1)
                              "invalid timeoutMs")))
      (let ((result (call ctx "bash" (first case))))
        (is (eq t (getf result :is-error)))
        (is (search (second case) (text result)))))))

(test rejects-a-non-json-numeric-argument-before-tool-specific-validation
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "x" "description" "d"
                                        "timeoutMs" sb-ext:single-float-positive-infinity))))
    (is (eq t (getf result :is-error)))
    (is (search "tool execution arguments must be losslessly JSON-serializable" (text result)))))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(test registers-the-bash-schema-with-run-in-background-exposed-by-default
  (let* ((ctx (setup))
         (schemas (tool-runtime-schemas (registry-of ctx))))
    (is (equal '("bash") (map 'list (lambda (s) (getf s :name)) schemas)))
    (let* ((schema (first (coerce schemas 'list)))
           (parameters (getf schema :parameters)))
      (is (equal "object" (json-object-field parameters "type")))
      (is (equal '("command" "description")
                 (coerce (json-object-field parameters "required") 'list)))
      (is (member "run_in_background"
                  (keys-of (json-object-field parameters "properties"))
                  :test #'equal))
      (is (search "job_output" (getf schema :description))))))

(test contributes-the-exit-code-habit-as-its-prompt-section
  (let* ((ctx (setup))
         (prompts (host:context-get ctx +system-prompt-service-name+)))
    (system-prompt-section prompts ctx
                           (list :name "test:before-bash"
                                 :order (- (system-prompt-get-section-order prompts :tool-bash) 10)
                                 :text "before"))
    (system-prompt-section prompts ctx
                           (list :name "test:after-bash"
                                 :order (+ (system-prompt-get-section-order prompts :tool-bash) 10)
                                 :text "after"))
    (let* ((assembly (system-prompt-assemble prompts ctx))
           (sections (getf assembly :sections))
           (names (map 'list (lambda (s) (getf s :name)) sections)))
      (is (equal '("harness:identity" "deployment:persona-prefix" "test:before-bash"
                   "tool:bash" "test:after-bash" "deployment:persona-suffix")
                 names))
      (let ((section (find "tool:bash" sections :key (lambda (s) (getf s :name))
                                                :test #'equal)))
        (is (search "[exit code: N]" (getf section :text)))))))

(test unregisters-everything-when-the-service-is-deactivated
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess ctx)
    (mount-bash-local ctx '())
    (mount-shell-env ctx)
    (let ((fiber (mount-tool-bash ctx)))
      (is (= 1 (length (tool-runtime-schemas (registry-of ctx)))))
      (let* ((prompts (host:context-get ctx +system-prompt-service-name+))
             (names (map 'list (lambda (s) (getf s :name))
                         (getf (system-prompt-assemble prompts ctx) :sections))))
        (is (equal '("harness:identity" "deployment:persona-prefix" "tool:bash"
                     "deployment:persona-suffix")
                   names)))
      (host:fiber-dispose fiber)
      (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))
      (let* ((prompts (host:context-get ctx +system-prompt-service-name+))
             (names (map 'list (lambda (s) (getf s :name))
                         (getf (system-prompt-assemble prompts ctx) :sections))))
        (is (equal '("harness:identity" "deployment:persona-prefix"
                     "deployment:persona-suffix")
                   names))))))

(test requires-the-shell-executor-as-a-constructor-dependency
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (mount-shell-env ctx)
    ;; The native service takes the executor as a constructor argument, so a
    ;; composition without one cannot construct it at all — the source plugin
    ;; instead stayed pending on its inject list until `shell' appeared.
    (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))
    (is (signals-p (lambda () (mount-tool-bash ctx))))
    (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))))

(test applies-the-built-in-background-default-when-register-bash-receives-an-empty-config
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess ctx)
    (mount-bash-local ctx '())
    (mount-shell-env ctx)
    (register-bash ctx (tool-bash-services ctx) (make-tool-bash-config '()))
    (let* ((schema (schema-of ctx "bash"))
           (properties (json-object-field (getf schema :parameters) "properties")))
      (is (member "run_in_background" (keys-of properties) :test #'equal)))))

;;; ---------------------------------------------------------------------------
;;; Session-cwd routing
;;; ---------------------------------------------------------------------------

(test defaults-bash-to-the-agents-session-cwd
  (let ((ctx (setup)))
    (is (search "/tmp"
                (text (call ctx "bash" (list "command" "pwd" "description" "pwd")
                            :agent (make-fake-agent "c" :cwd "/tmp")))))))

(test an-explicit-absolute-workdir-overrides-the-session-cwd
  (let ((ctx (setup)))
    (is (search "/tmp"
                (text (call ctx "bash"
                            (list "command" "pwd" "description" "pwd" "workdir" "/tmp")
                            :agent (make-fake-agent "c" :cwd "/")))))))

(test a-relative-workdir-is-resolved-against-the-session-cwd
  (let ((ctx (setup)))
    ;; session cwd /usr + relative 'bin' → /usr/bin
    (is (search "/usr/bin"
                (text (call ctx "bash"
                            (list "command" "pwd" "description" "pwd" "workdir" "bin")
                            :agent (make-fake-agent "c" :cwd "/usr")))))))

(test two-sessions-with-different-cwds-each-run-bash-in-their-own-dir
  (let ((ctx (setup)))
    (is (search "/usr"
                (text (call ctx "bash" (list "command" "pwd" "description" "pwd")
                            :agent (make-fake-agent "c1" :cwd "/usr")))))
    (is (search "/tmp"
                (text (call ctx "bash" (list "command" "pwd" "description" "pwd")
                            :agent (make-fake-agent "c2" :cwd "/tmp")))))))

(test falls-back-to-the-executor-default-when-the-agent-has-no-session-cwd
  (let* ((ctx (setup))
         (result (call ctx "bash" (list "command" "pwd" "description" "pwd"))))
    (is (null (getf result :is-error)))
    (is (plusp (length (string-trim '(#\Space #\Newline #\Return) (text result)))))))

;;; ---------------------------------------------------------------------------
;;; UI presentation
;;; ---------------------------------------------------------------------------

(defun bash-definition (ctx)
  "The registered `bash' definition of CTX."
  (tool-runtime-get (registry-of ctx) "bash"))

(test present-call-renders-a-foreground-run-as-a-terminal-card
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-call")))
    (is (equal (list :card :terminal :title "ls -la src" :description "List files in src")
               (funcall present (list "command" "ls -la src" "description" "List files in src"))))
    (is (equal (list :card :terminal :title "pwd" :description "Print dir" :cwd "/tmp/x")
               (funcall present (list "command" "pwd" "description" "Print dir" "workdir" "/tmp/x"))))))

(test present-result-carries-raw-output-and-a-parsed-exit-pill
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "printf \"hi\\n\\n\"" "description" "echo")))
    (is (equal (list :card :terminal :output (format nil "hi~%~%") :exit-code 0)
               (funcall present args (list :content (vector (list :type :text :text (format nil "hi~%~%")))
                                           :is-error nil))))))

(test present-result-parses-a-non-zero-exit-and-a-signal-kill
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "x" "description" "x")))
    (is (equal (list :card :terminal :output "oops" :exit-code 3)
               (funcall present args
                        (list :content (vector (list :type :text :text (format nil "oops~%[exit code: 3]")))
                              :is-error nil))))
    (is (equal (list :card :terminal :output "gone" :signal "SIGKILL")
               (funcall present args
                        (list :content (vector (list :type :text
                                                     :text (format nil "gone~%[killed by signal: SIGKILL]")))
                              :is-error nil))))))

(test present-result-keeps-markers-a-pill-cannot-show-in-the-output
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "x" "description" "x")))
    (is (equal (list :card :terminal
                     :output (format nil "slow~%[timed out after 100ms]")
                     :exit-code 143)
               (funcall present args
                        (list :content (vector (list :type :text
                                                     :text (format nil "slow~%[timed out after 100ms]~%[exit code: 143]")))
                              :is-error nil))))))

(test present-result-exit-parse-round-trips-render-result
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "x" "description" "x")))
    (dolist (case (list (list (wire-run) (list :exit-code 0))
                        (list (wire-run :exit-code 7) (list :exit-code 7))
                        (list (wire-run :exit-code 'null :signal "SIGTERM") (list :signal "SIGTERM"))
                        (list (wire-run :timed-out t) (list :exit-code 0))))
      (let* ((rendered (render-result (first case)))
             (out (funcall present args
                           (list :content (vector (list :type :text :text rendered))
                                 :is-error nil)))
             (exit (append (when (getf out :exit-code) (list :exit-code (getf out :exit-code)))
                           (when (getf out :signal) (list :signal (getf out :signal))))))
        (is (equal (second case) exit))
        (is (not (search "[exit code: " (getf out :output))))
        (is (not (search "[killed by signal: " (getf out :output))))))))

(test present-result-does-not-read-marker-like-text-as-a-failure
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "x" "description" "x")))
    (is (equal (list :card :terminal :output "[exit code: 5]" :exit-code 0)
               (funcall present args
                        (list :content (vector (list :type :text :text "[exit code: 5]"))
                              :is-error nil))))
    (is (equal (list :card :terminal :output "[killed by signal: SIGKILL]" :exit-code 0)
               (funcall present args
                        (list :content (vector (list :type :text :text "[killed by signal: SIGKILL]"))
                              :is-error nil))))))

(test present-call-and-result-use-a-generic-card-for-a-background-ack
  (let* ((ctx (setup))
         (definition (bash-definition ctx))
         (present-call (json-object-field definition "present-call"))
         (present-result (json-object-field definition "present-result")))
    (is (equalp (list :card :generic :title "sleep 100" :kind :execute
                      :raw-input "sleep 100"
                      :content (vector (list :type :text :text "wait")))
                (funcall present-call (list "command" "sleep 100" "description" "wait"
                                           "run_in_background" t))))
    (is (equalp (list :card :generic
                      :content (vector (list :type :text
                                             :text (format nil "```console~%started background job bash-1~%```"))))
                (funcall present-result
                        (list "command" "sleep 100" "description" "wait" "run_in_background" t)
                        (list :content (vector (list :type :text :text "started background job bash-1"))
                              :is-error nil))))))

(test present-result-uses-a-generic-card-for-an-error
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result")))
    (is (equalp (list :card :generic
                      :content (vector (list :type :text
                                             :text (format nil "```console~%tool call aborted~%```"))))
                (funcall present (list "command" "x" "description" "x")
                        (list :content (vector (list :type :text :text "tool call aborted"))
                              :is-error t))))))

(test present-result-leaves-a-non-text-or-multi-block-result-untouched
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-result"))
         (args (list "command" "x" "description" "x")))
    (is (null (funcall present args
                       (list :content (vector (list :type :reasoning :text "unexpected"))
                             :is-error nil))))
    (is (null (funcall present args (list :content (vector) :is-error nil))))
    (is (null (funcall present args
                       (list :content (vector (list :type :text :text "a")
                                              (list :type :text :text "b"))
                             :is-error nil))))))

(test present-call-soft-validates-malformed-args
  (let* ((ctx (setup))
         (present (json-object-field (bash-definition ctx) "present-call")))
    ;; define-tool soft-validates replayed logged args before presentation.
    (is (null (funcall present (list "command" "ls"))))))

;;; ---------------------------------------------------------------------------
;;; The two background-composition guards
;;; ---------------------------------------------------------------------------

(defclass counting-start-executor (shell-executor)
  ((starts :initform 0 :accessor counting-starts))
  (:documentation
   "An executor that records whether a background start boundary was crossed."))

(defun mount-counting-start-executor (ctx)
  "Mount a fresh counting executor over CTX, as the tree's row would."
  (eikonal.harness.test-support.shell-testkit:mount-native-shell
   ctx (make-instance 'counting-start-executor)))

(defmethod shell-sandbox-mode ((executor counting-start-executor)) nil)

(defmethod shell-resolve ((executor counting-start-executor) request)
  (let ((signal (shell-exec-request-signal request)))
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request) "/x")
                  :timeout-ms (or (shell-exec-request-timeout-ms request) 0)
                  :stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request) 64000))
            (when signal (list :signal signal))
            (list :sandbox-policy (shell-exec-request-sandbox-policy request)))))

(defmethod shell-run ((executor counting-start-executor) spec)
  (declare (ignore executor spec))
  (error "unused"))

(defmethod shell-start ((executor counting-start-executor) spec)
  (declare (ignore spec))
  (incf (counting-starts executor))
  (make-instance 'shell-process :status :completed :exit-code 0 :signal nil))

(defun boot-counting (&key controller)
  "A deployment over the counting executor.

CONTROLLER, when true, also attaches a global job controller; the job registry is
mounted either way, so the preflight-refusal case can reach `jobs.start'."
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (mount-local-jobs ctx)
    (when controller
      (job-registry-attach-controller (root-get ctx +jobs-service-name+) ctx "test-controller"))
    (mount-counting-start-executor ctx)
    (mount-shell-env ctx)
    (mount-tool-bash ctx)
    ctx))

(test a-pre-aborted-background-call-is-skipped-before-the-process-starts
  (let* ((ctx (boot-counting :controller t))
         (controller (make-abort-signal))
         (result nil))
    (abort-signal-abort controller)
    (setf result (call ctx "bash"
                       (list "command" "sleep 60" "description" "test command"
                             "run_in_background" t)
                       :signal controller))
    (is (eq t (getf result :is-error)))
    (is (equal (list :message "tool call aborted before dispatch"
                     :info (list :name "AbortError" :code +tool-aborted-before-dispatch+))
               (getf result :error)))
    (is (equal "Error: tool call aborted before dispatch" (text result)))
    (is (= 0 (counting-starts (shell-of ctx))))))

(test never-spawns-the-process-when-start-preflight-throws
  (let* ((ctx (boot-counting))
         (result (call ctx "bash" (list "command" "sleep 60" "description" "test command"
                                        "run_in_background" t))))
    (is (eq t (getf result :is-error)))
    (is (search "no job controller serves this agent" (text result)))
    ;; Declare-then-execute: the failed preflight means no process ever ran.
    (is (= 0 (counting-starts (shell-of ctx))))))

(test enable-run-in-background-false-removes-the-parameter-and-flips-the-description
  (let* ((ctx (setup :config (list :enable-run-in-background nil)))
         (schema (schema-of ctx "bash"))
         (properties (json-object-field (getf schema :parameters) "properties")))
    (is (equal '("command" "description" "timeoutMs" "workdir") (keys-of properties)))
    (is (search "Background execution is not available" (getf schema :description)))
    (is (not (search "run_in_background" (getf schema :description))))
    ;; The registry-held definition agrees (schema and capability never disagree).
    (let* ((definition (tool-runtime-get (registry-of ctx) "bash"))
           (held (json-object-field (getf definition "parameters") "properties")))
      (is (not (member "run_in_background" (keys-of held) :test #'equal))))
    ;; Schema omission is advertising; execution must also enforce the opt-out.
    (let ((forced (call ctx "bash" (list "command" "echo hi" "description" "test command"
                                         "run_in_background" t))))
      (is (eq t (getf forced :is-error)))
      (is (search "run_in_background is disabled for this deployment" (text forced))))
    (let ((foreground (call ctx "bash" (list "command" "echo hi"
                                             "description" "test command"))))
      (is (null (getf foreground :is-error))))))

(test the-declared-background-default-and-an-explicit-false-stay-distinct
  ;; The defconfig declares upstream's `z.boolean().default(true)': an omitted
  ;; key resolves to true, and an explicit false survives as false.
  (is (eq t (tool-bash-config-enable-run-in-background
             (make-tool-bash-config '()))))
  (is (null (tool-bash-config-enable-run-in-background
             (make-tool-bash-config (list :enable-run-in-background nil)))))
  (is (typep (signalled-condition
              (lambda ()
                (make-tool-bash-config (list :enable-run-in-background "yes"))))
             'config-type-error))
  ;; The capability follows the resolved key.
  (let ((absent (setup)))
    (is (member "run_in_background"
                (keys-of (json-object-field (getf (schema-of absent "bash") :parameters)
                                            "properties"))
                :test #'equal)))
  (let ((disabled (setup :config (list :enable-run-in-background nil))))
    (is (not (member "run_in_background"
                     (keys-of (json-object-field (getf (schema-of disabled "bash") :parameters)
                                                 "properties"))
                     :test #'equal)))))
