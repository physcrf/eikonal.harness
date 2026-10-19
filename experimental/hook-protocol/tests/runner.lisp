;;;; runner.lisp --- the command runner, durable events, and detached runs

(in-package #:eikonal.harness.hook.hook-protocol/tests)

(in-suite hook-protocol-suite)

(defclass fake-executor (shell-executor)
  ((resolved :initform nil :accessor fake-executor-resolved)
   (result :initarg :result :initform nil :reader fake-executor-result)
   (failure :initarg :failure :initform nil :reader fake-executor-failure)))

(defmethod shell-resolve ((executor fake-executor) request)
  (setf (fake-executor-resolved executor) request)
  request)

(defmethod shell-run ((executor fake-executor) spec)
  (declare (ignore spec))
  (let ((failure (fake-executor-failure executor)))
    (when failure
      (error failure)))
  (fake-executor-result executor))

(defun run-result (&key (exit-code 0) (stdout "") (stderr ""))
  (list :exit-code exit-code
        :stdout (list :text stdout :truncated nil)
        :stderr (list :text stderr :truncated nil)))

(defun runner-executor (&key result failure)
  (make-instance 'fake-executor
                 :ctx (cordis:make-context)
                 :result result
                 :failure failure))

(defun options (&key payload env cwd signal trailing-newline
                     (default-timeout-ms 600000) expected-event-name)
  (append (list :payload payload
                :default-timeout-ms default-timeout-ms)
          (when env (list :env env))
          (when cwd (list :cwd cwd))
          (when signal (list :signal signal))
          (when trailing-newline (list :trailing-newline t))
          (when expected-event-name (list :expected-event-name expected-event-name))))

(defun clock (&rest values)
  "A clock answering VALUES in order, then the last one forever."
  (let ((remaining values))
    (lambda ()
      (if (rest remaining)
          (pop remaining)
          (first remaining)))))

(test the-runner-decodes-output-and-reports-the-duration
  (let* ((executor (runner-executor
                    :result (run-result :stdout "{\"decision\":\"block\",\"reason\":\"no\"}")))
         (result (run-hook executor (make-command-hook :command "check.sh")
                           (options :payload (list "session" "s1"))
                           (clock 1000 1042))))
    (is (equal "block" (hook-output-decision (getf result :output))))
    (is (equal "no" (hook-output-reason (getf result :output))))
    (is (= 42 (getf result :duration-ms)))
    ;; The resolved request carries the command, the stdin framing, and the
    ;; default timeout.
    (let ((request (fake-executor-resolved executor)))
      (is (equal "check.sh" (eikonal.harness.shell.shell:shell-exec-request-command request)))
      (is (= 600000 (eikonal.harness.shell.shell:shell-exec-request-timeout-ms request)))
      (is (equal "{\"session\":\"s1\"}" (eikonal.harness.shell.shell:shell-exec-request-stdin request))))))

(test a-per-hook-timeout-overrides-the-default-and-framing-follows-the-dialect
  (let* ((executor (runner-executor :result (run-result)))
         (hook (make-command-hook :command "check.sh" :timeout-sec 3)))
    (run-hook executor hook
              (options :payload (list "a" 1) :trailing-newline t :cwd "/tmp" :env '(("X" . "1")))
              (clock 0 0))
    (let ((request (fake-executor-resolved executor)))
      (is (= 3000 (eikonal.harness.shell.shell:shell-exec-request-timeout-ms request)))
      (is (equal "/tmp" (eikonal.harness.shell.shell:shell-exec-request-workdir request)))
      (is (equal '("X" . "1") (assoc "X" (eikonal.harness.shell.shell:shell-exec-request-env request) :test #'equal)))
      ;; The trailing newline is the CC dialect's framing.
      (is (char= #\Newline (char (eikonal.harness.shell.shell:shell-exec-request-stdin request)
                                (1- (length (eikonal.harness.shell.shell:shell-exec-request-stdin request)))))))))

(test an-executor-failure-becomes-an-outcome-with-no-exit-code
  (let* ((executor (runner-executor :failure (make-condition 'simple-error
                                                             :format-control "no shell")))
         (result (run-hook executor (make-command-hook :command "x")
                           (options :payload '()) (clock 5 9)))
         (output (getf result :output)))
    (is (null (hook-output-exit-code output)))
    (is (search "no shell" (hook-output-stderr output)))
    (is (= 4 (getf result :duration-ms)))))

;;; ---------------------------------------------------------------------------
;;; Durable events
;;; ---------------------------------------------------------------------------

(defun session-events-of (session type)
  (remove type (coerce (eikonal.harness.core.session:session-events session) 'list)
          :key #'eikonal.harness.core.session:event-type :test-not #'equal))

(defun last-event (session type)
  (first (last (session-events-of session type))))

(test summarize-stderr-trims-caps-and-omits-blank
  (is (null (summarize-stderr "   " 100)))
  (is (equal "boom" (summarize-stderr (format nil "  boom~%") 100)))
  (is (equal "bo…" (summarize-stderr "boom" 2))))

(test the-invoked-event-records-the-invocation
  (let ((session (eikonal.harness.core.session:session-create "hook-invoked")))
    (append-hook-invoked session (list :turn 1 :point "PreToolUse"
                                       :dialect "claude-code" :handler-id "h1"
                                       :matcher "Bash"))
    (let ((data (eikonal.harness.core.session:event-data (last-event session :hook/invoked))))
      (is (= 1 (getf data :turn)))
      (is (equal "PreToolUse" (getf data :point)))
      (is (equal "claude-code" (getf data :dialect)))
      (is (equal "h1" (getf data :handler-id)))
      (is (equal "Bash" (getf data :matcher))))
    ;; An absent matcher is omitted rather than stated empty.
    (append-hook-invoked session (list :turn 1 :point "Stop"
                                       :dialect "codex" :handler-id "h2"))
    (let ((last (last-event session :hook/invoked)))
      (is (not (member :matcher (eikonal.harness.core.session:event-data last)))))))

(test the-result-event-derives-decision-and-summary
  (let ((session (eikonal.harness.core.session:session-create "hook-result")))
    (append-hook-result session
                        (list :turn 1 :point "PreToolUse" :handler-id "h1"
                              :output (make-hook-output :decision "deny" :exit-code 0
                                                        :stderr "  nope  ")
                              :stderr-summary-max-chars 3
                              :duration-ms 12))
    (let ((data (eikonal.harness.core.session:event-data (last-event session :hook/result))))
      (is (equal "deny" (getf data :decision)))
      (is (= 0 (getf data :exit-code)))
      (is (equal "nop…" (getf data :stderr-summary)))
      (is (= 12 (getf data :duration-ms)))))
  (let ((session (eikonal.harness.core.session:session-create "hook-result-stop")))
    ;; `continue:false' without a decision records `stop'; an absent exit code and
    ;; blank stderr stay omitted.
    (append-hook-result session
                        (list :turn 2 :point "Stop" :handler-id "h2"
                              :output (make-hook-output :continue :false)
                              :stderr-summary-max-chars 100
                              :duration-ms 3))
    (let ((data (eikonal.harness.core.session:event-data (last-event session :hook/result))))
      (is (equal "stop" (getf data :decision)))
      (is (not (member :exit-code data)))
      (is (not (member :stderr-summary data))))))

;;; ---------------------------------------------------------------------------
;;; Detached runs
;;; ---------------------------------------------------------------------------

(test draining-aborts-the-signal-and-runs-every-tracked-chain
  (let* ((tracker (create-detached-runs))
         (ran '()))
    (is (not (eikonal.harness.util.timeout:abort-signal-aborted-p (detached-runs-signal tracker))))
    (detached-runs-track tracker (lambda () (push :first ran)))
    (detached-runs-track tracker (lambda () (push :second ran)))
    (multiple-value-bind (ok refusals) (detached-runs-drain tracker)
      (is (not (null ok)))
      (is (null refusals)))
    (is (eikonal.harness.util.timeout:abort-signal-aborted-p (detached-runs-signal tracker)))
    ;; Chains run in tracking order.
    (is (equal '(:first :second) (nreverse ran)))
    (is (null (detached-runs-runs tracker)))))

(test a-refusing-chain-is-absorbed-and-reported
  (let ((tracker (create-detached-runs)))
    (detached-runs-track tracker (lambda () (error "boom")))
    (multiple-value-bind (ok refusals) (detached-runs-drain tracker)
      (is (not ok))
      (is (= 1 (length refusals)))
      (is (search "boom" (princ-to-string (first refusals)))))))

;;; ---------------------------------------------------------------------------
;;; The shared run-point
;;; ---------------------------------------------------------------------------

(defun point-groups (&rest hooks)
  (list (make-matcher-group :matcher "Bash" :hooks hooks)))

(test an-empty-group-list-is-neutral
  (let ((merged (run-point '() (runner-executor) (list :point "PreToolUse"
                                                       :dialect "claude-code"))))
    (is (equal "none" (merged-hook-outcome-decision merged)))))

(test every-matched-hook-runs-in-order-and-is-recorded
  (let* ((executor (runner-executor :result (run-result :stdout "{\"decision\":\"block\",\"reason\":\"why\"}")))
         (session (eikonal.harness.core.session:session-create "hook-run-point"))
         (counter (make-handler-counter))
         (options (list :payload (list "hook_event_name" "PreToolUse")
                        :default-timeout-ms 600000
                        :cwd "/repo" :signal nil :trailing-newline t
                        :expected-event-name "PreToolUse"
                        :session session :turn 1
                        :point "PreToolUse" :dialect "claude-code"
                        :counter counter
                        :stderr-summary-max-chars 100
                        :now (clock 0 1)))
         (merged (run-point (point-groups (make-command-hook :command "a.sh")
                                          (make-command-hook :command "b.sh"))
                            executor options)))
    (is (equal "deny" (merged-hook-outcome-decision merged)))
    ;; Each hook wrote its durable pair, and the ids are bridge-scoped and ordered.
    (is (= 2 (length (session-events-of session :hook/invoked))))
    (is (= 2 (length (session-events-of session :hook/result))))
    (is (equal "claude-code:PreToolUse:1"
               (getf (eikonal.harness.core.session:event-data (first (session-events-of session :hook/invoked)))
                     :handler-id)))
    (is (equal "claude-code:PreToolUse:2"
               (getf (eikonal.harness.core.session:event-data (second (session-events-of session :hook/invoked)))
                     :handler-id)))
    (let ((request (fake-executor-resolved executor)))
      ;; The resolved request is the last hook's; the stdin payload states cwd.
      (is (equal (format nil "{\"hook_event_name\":\"PreToolUse\",\"cwd\":\"/repo\"}~%")
                 (eikonal.harness.shell.shell:shell-exec-request-stdin request))))))

(test clean-plain-stdout-becomes-context-only-when-asked
  (let ((executor (runner-executor :result (run-result :stdout "plain note")))
        (options (list :payload '() :default-timeout-ms 1000 :cwd "/repo"
                       :plain-stdout-as-context t :point "SessionStart"
                       :dialect "codex" :counter (make-handler-counter)
                       :now (clock 0 1))))
    (let ((merged (run-point (point-groups (make-command-hook :command "x"))
                             executor options)))
      (is (equalp (vector "plain note") (merged-hook-outcome-additional-context merged))))
    ;; Without the option, plain stdout stays stdout.
    (let ((merged (run-point (point-groups (make-command-hook :command "x"))
                             executor (list* :plain-stdout-as-context nil options))))
      (is (zerop (length (merged-hook-outcome-additional-context merged)))))))
