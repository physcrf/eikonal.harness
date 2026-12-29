;;;; tool-jobs.lisp --- the behavior suite
;;;;
;;;; Port of `jobs/tool-jobs/tests/tool-jobs.spec.ts'.  Every case keeps its
;;;; upstream name where the port can state the same fact; the adaptations are
;;;; stated once here rather than repeated:
;;;;
;;;;   * settlement is synchronous, so the upstream `await tick()' after settling
;;;;     a producer has no counterpart (see SUITE.LISP's header);
;;;;   * a wait that must be IN FLIGHT runs on a helper thread, because a Common
;;;;     Lisp `wait' blocks (see RUN-ASYNC);
;;;;   * the `presentCall' comparison is a plist comparison rather than a
;;;;     `toEqual' on an object, and the empty job_list arguments are
;;;;     `+EMPTY-OBJECT+' rather than `{}';
;;;;   * `JobOutcome' is the keyword-keyed plist `(:STATUS … :DETAIL … :OUTPUT …)'.

(in-package #:eikonal.harness.native.tool-jobs/tests)

(in-suite tool-jobs-suite)

;;; ---------------------------------------------------------------------------
;;; tool-jobs setup
;;; ---------------------------------------------------------------------------

(test attaches-the-job-controller-on-load-and-detaches-it-with-the-fiber
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (is (not (signals-p (lambda ()
                          (job-registry-start (jobs-of ctx)
                                              (getf (producer) :spec))))))
    (fiber-dispose (getf handles :tools-fiber))
    (is (signalled-with "no job controller serves this agent"
                        (lambda ()
                          (job-registry-start (jobs-of ctx)
                                              (getf (producer) :spec)))))))

(test rejects-a-config-whose-default-wait-exceeds-the-cap
  (let* ((ctx (bare-context))
         (fiber (mount-tool-jobs ctx
                                 (list :wait-timeout-ms 100 :max-wait-timeout-ms 50))))
    (is (eq :failed (fiber-state fiber)))
    (is (signalled-with "waitTimeoutMs (100) exceeds maxWaitTimeoutMs (50)"
                        (lambda () (fiber-await fiber))))))

(test defaults-delivery-to-wakeup-and-rejects-an-unknown-lane
  (multiple-value-bind (value issues)
      (resolve-tool-jobs-config (make-tool-jobs-config '()))
    (is (null issues))
    (is (eq :wakeup (getf value :completion-delivery)))
    (is (= 3 (getf value :max-consecutive-wakes))))
  (is (signals-p
       (lambda ()
         (make-tool-jobs-config (list :completion-delivery :loud)))))
  (is (not (null (nth-value 1 (resolve-tool-jobs-config
                               (make-tool-jobs-config
                                (list :max-consecutive-wakes 0))))))))

(test rejects-a-wake-budget-that-cannot-bound-anything
  (labels ((load-with (budget)
             "Report the load outcome as text: a resolved fiber is not printable."
             (let* ((ctx (bare-context))
                    (fiber (mount-tool-jobs ctx
                                            (list :max-consecutive-wakes budget))))
               (if (eq :failed (fiber-state fiber))
                   (handler-case (progn (fiber-await fiber) "loaded")
                     (error (condition) (princ-to-string condition)))
                   "loaded"))))
    ;; The field exists to bound runaway waking; a fractional budget counts
    ;; nothing and an infinite one removes the bound it was configured for.
    (is (search "maxConsecutiveWakes" (load-with sb-ext:double-float-positive-infinity)))
    (is (search "maxConsecutiveWakes" (load-with 2.5)))
    (is (string= "loaded" (load-with 1)))))

(test renders-status-lines-with-and-without-producer-detail
  (let ((base (list :id "bash-1" :kind "bash" :label "x"
                    :started-at 0 :reported nil :status :running)))
    (is (string= "[status: running]" (status-line base)))
    (is (string= "[status: completed, exit code: 0]"
                 (status-line (list* :status :completed :detail "exit code: 0" base))))))

(test applies-the-built-in-wait-bounds-when-a-bare-config-arrives
  ;; The programmatic entry point must stand on the defconfig's defaults when it is
  ;; called without the service's configuration channel.
  (let ((ctx (bare-context)))
    (register-tool-jobs ctx (job-services ctx) (make-tool-jobs-config '()))
    (is (not (null (tool-runtime-get (tools-of ctx) "job_output"))))
    (is (not (signals-p (lambda ()
                          (job-registry-start (jobs-of ctx)
                                              (getf (producer) :spec))))))))

;;; ---------------------------------------------------------------------------
;;; job_output
;;; ---------------------------------------------------------------------------

(test reads-a-consuming-delta-with-a-trailing-status-line
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (chunks (list (nl "line one" "") "")))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :read-output (lambda () (or (pop chunks) "")))
                              :spec))
    (let ((first (call ctx "job_output" (list "job_id" "bash-1"))))
      (is (not (getf first :is-error)))
      (let* ((value (getf first :value))
             (job (field value "job")))
        (is (string= (nl "line one" "") (field value "text")))
        (is (string= "bash-1" (field job "id")))
        (is (string= "bash" (field job "kind")))
        (is (string= "sleep 60" (field job "label")))
        (is (string= "running" (field job "status")))
        (is (null (field job "ownerSession")))
        (is (null (field job "reported"))))
      ;; A body already ending in a newline gets no doubled separator.
      (is (string= (nl "line one" "[status: running]") (text first)))
      (is (string= (nl "(no new output)" "[status: running]")
                   (text (call ctx "job_output" (list "job_id" "bash-1"))))))))

(test returns-the-final-output-of-a-settled-final-output-job
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (p (producer :kind "subagent" :label "research")))
    (job-registry-start (jobs-of ctx) (getf p :spec))
    (is (string= (nl "(no new output)" "[status: running]")
                 (text (call ctx "job_output" (list "job_id" "subagent-1")))))
    (settle-producer p (list :status :completed :detail "completed" :output "the answer"))
    (is (string= (nl "the answer" "[status: completed, completed]")
                 (text (call ctx "job_output" (list "job_id" "subagent-1")))))))

(test applies-a-producer-limit-to-the-complete-body-and-status-result
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :output-limit-bytes 48
                                        :read-output (lambda () (repeat "界" 100)))
                              :spec))
    (let ((output (text (call ctx "job_output" (list "job_id" "bash-1")))))
      (is (<= (utf8-length output) 48))
      (is (search "[status: running]" output)))))

(test preserves-empty-and-newline-terminated-output-under-a-producer-limit
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (chunks (list "" (nl "line" ""))))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :output-limit-bytes 64
                                        :read-output (lambda () (or (pop chunks) "")))
                              :spec))
    (is (string= (nl "(no new output)" "[status: running]")
                 (text (call ctx "job_output" (list "job_id" "bash-1")))))
    (is (string= (nl "line" "[status: running]")
                 (text (call ctx "job_output" (list "job_id" "bash-1")))))))

(test bounds-post-policy-output-without-restoring-the-canonical-status-rendering
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :output-limit-bytes 64
                                        :read-output (lambda () "canonical output"))
                              :spec))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (if (equal (execution-name exec) "job_output")
                      (list :kind :accept
                            :content (vector (list :type :text
                                                   :text (repeat "p" 1000))))
                      (funcall next))))
    (let ((result (call ctx "job_output" (list "job_id" "bash-1"))))
      (is (<= (utf8-length (text result)) 64))
      (is (search "[result truncated]" (text result)))
      (is (not (search "[status: running]" (text result)))))))

(test applies-a-producer-limit-to-a-normalized-read-failure
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :output-limit-bytes 64
                                        :read-output (lambda () (error (repeat "read failed: " 100))))
                              :spec))
    (let ((result (call ctx "job_output" (list "job_id" "bash-1"))))
      (is (getf result :is-error))
      (is (<= (utf8-length (text result)) 64))
      (is (search "[result truncated]" (text result))))))

(test bounds-pre-around-and-post-execute-policy-outcomes-and-failures
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (dotimes (index 5)
      (job-registry-start (jobs-of ctx)
                          (getf (producer :output-limit-bytes 64) :spec)))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (let ((job-id (field (execution-arguments exec) "job_id")))
                    (cond ((equal job-id "bash-1")
                           (list :kind :deny :reason (repeat "d" 1000)))
                          ((equal job-id "bash-3")
                           (error (repeat "pre failed: " 100)))
                          (t (funcall next))))))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (let ((job-id (field (execution-arguments exec) "job_id")))
                    (cond ((equal job-id "bash-2")
                           (list :content (vector) :is-error nil
                                 :value (list "text" (repeat "a" 1000)
                                              "job" (list "id" "bash-2" "kind" "bash"
                                                          "label" "sleep 60"
                                                          "status" "running"
                                                          "startedAt" 0))))
                          ((equal job-id "bash-4")
                           (error (repeat "around failed: " 100)))
                          (t (funcall next))))))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (if (equal (field (execution-arguments exec) "job_id") "bash-5")
                      (error (repeat "post failed: " 100))
                      (funcall next))))
    (let ((denied (call ctx "job_output" (list "job_id" "bash-1"))))
      (is (getf denied :is-error))
      (is (<= (utf8-length (text denied)) 64))
      (is (search "[result truncated]" (text denied))))
    (let ((short-circuited (call ctx "job_output" (list "job_id" "bash-2"))))
      (is (not (getf short-circuited :is-error)))
      (is (<= (utf8-length (text short-circuited)) 64))
      (is (search "[output truncated]" (text short-circuited))))
    (dolist (failure (list (call ctx "job_output" (list "job_id" "bash-3"))
                           (call ctx "job_output" (list "job_id" "bash-4"))
                           (call ctx "job_output" (list "job_id" "bash-5"))))
      (is (getf failure :is-error))
      (is (<= (utf8-length (text failure)) 64))
      (is (search "[result truncated]" (text failure))))))

(test wait-true-blocks-until-settlement-and-reports-the-terminal-state
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (p (producer :kind "subagent" :label "research")))
    (job-registry-start (jobs-of ctx) (getf p :spec))
    (multiple-value-bind (box thread)
        (run-async (lambda ()
                     (call ctx "job_output" (list "job_id" "subagent-1" "wait" t))))
      (await-waiter ctx "subagent-1")
      (settle-producer p (list :status :completed :output "done deal"))
      (multiple-value-bind (value condition) (await-async box thread)
        (is (null condition))
        (is (string= (nl "done deal" "[status: completed]") (text value)))))))

(test wait-true-times-out-against-the-configured-cap-and-leaves-the-job-alive
  (let* ((handles (setup (list :wait-timeout-ms 10 :max-wait-timeout-ms 20)))
         (ctx (getf handles :ctx)))
    (job-registry-start (jobs-of ctx) (getf (producer) :spec))
    ;; A model-supplied timeout far above the cap is clamped.
    (is (string= (nl "(no new output)" "[status: running]")
                 (text (call ctx "job_output"
                             (list "job_id" "bash-1" "wait" t "timeout_ms" 600000)))))))

(test a-wait-yields-to-a-user-steer-queued-for-the-current-step
  (let* ((handles (setup (list :wait-timeout-ms 30000 :max-wait-timeout-ms 30000)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let* ((p (producer :owner owner :label "sleep 60"))
             (id (job-registry-start (jobs-of ctx) (getf p :spec))))
        ;; The user types while the model is waiting: a chat steer, queued for the
        ;; current step rather than for a later turn.
        (inbox-append (agent-inbox owner) :next-step
                      (create-user-message (vector (list :type :text :text "wait, stop"))
                                           (list :kind :user)))
        (let* ((started (get-internal-real-time))
               (result (call ctx "job_output"
                             (list "job_id" id "wait" t "timeout_ms" 30000)
                             owner))
               (elapsed-ms (/ (- (get-internal-real-time) started)
                              (/ internal-time-units-per-second 1000.0))))
          (is (search "[status: running, user steered]" (text result)))
          ;; It returned long before the deadline: the steer ended the wait.
          (is (< elapsed-ms 5000))
          (is (eq :running (job-snapshot-status (job-registry-get (jobs-of ctx) id owner)))))))))

(test a-wait-ignores-input-queued-for-a-later-turn
  (let* ((handles (setup (list :wait-timeout-ms 20 :max-wait-timeout-ms 20)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let* ((p (producer :owner owner :label "sleep 60"))
             (id (job-registry-start (jobs-of ctx) (getf p :spec))))
        ;; A prompt for the NEXT turn is not a decision to stop waiting now.
        (inbox-append (agent-inbox owner) :next-turn
                      (create-user-message (vector (list :type :text :text "next please"))
                                           (list :kind :user)))
        (let ((result (call ctx "job_output"
                            (list "job_id" id "wait" t "timeout_ms" 600000)
                            owner)))
          (is (string= (nl "(no new output)" "[status: running]") (text result))))))))

(test rejects-an-empty-or-unknown-job-id-as-an-errored-result
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (is (getf (call ctx "job_output" (list "job_id" "")) :is-error))
    (let ((unknown (call ctx "job_output" (list "job_id" "bash-99"))))
      (is (getf unknown :is-error))
      (is (search "unknown job bash-99" (text unknown))))))

;;; ---------------------------------------------------------------------------
;;; job_list
;;; ---------------------------------------------------------------------------

(test lists-caller-visible-jobs-and-renders-the-empty-case
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (is (string= "(no background jobs)" (text (call ctx "job_list" +empty-object+))))
    (multiple-value-bind (alice alice-fiber) (spawn-fake ctx "sess-alice")
      (declare (ignore alice-fiber))
      (register-owner ctx alice)
      (job-registry-start (jobs-of ctx)
                          (getf (producer :owner alice :label "pnpm test") :spec))
      (job-registry-start (jobs-of ctx)
                          (getf (producer :kind "subagent" :label "open research") :spec))
      (let ((p (producer :owner alice :label "build")))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed :detail "exit code: 0")))
      (let ((listed (call ctx "job_list" +empty-object+ alice)))
        (is (not (getf listed :is-error)))
        (let ((value (getf listed :value)))
          (is (= 3 (length value)))
          (is (string= "bash-1" (field (aref value 0) "id")))
          (is (string= "pnpm test" (field (aref value 0) "label")))
          (is (string= "running" (field (aref value 0) "status")))
          (is (string= "bash-2" (field (aref value 2) "id")))
          (is (string= "completed" (field (aref value 2) "status")))
          (is (string= "exit code: 0" (field (aref value 2) "detail")))
          (loop for job across value
                do (is (null (field job "ownerSession")))
                   (is (null (field job "reported")))))
        (is (string= (format nil "~{~a~^~%~}"
                             (list "bash-1 [bash] running — pnpm test"
                                   "subagent-1 [subagent] running — open research"
                                   "bash-2 [bash] completed — build"))
                     (text listed))))
      ;; A different caller sees only the unowned job.
      (multiple-value-bind (bob bob-fiber) (spawn-fake ctx "sess-bob")
        (declare (ignore bob-fiber))
        (register-owner ctx bob)
        (is (string= "subagent-1 [subagent] running — open research"
                     (text (call ctx "job_list" +empty-object+ bob))))))))

;;; ---------------------------------------------------------------------------
;;; job_kill
;;; ---------------------------------------------------------------------------

(test requests-cancellation-with-the-forwarded-reason
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (p (producer)))
    (job-registry-start (jobs-of ctx) (getf p :spec))
    (let ((result (call ctx "job_kill" (list "job_id" "bash-1" "reason" "superseded"))))
      (is (not (getf result :is-error)))
      (let* ((value (getf result :value))
             (job (field value "job")))
        (is (string= "cancellation-requested" (field value "outcome")))
        (is (string= "bash-1" (field job "id")))
        (is (string= "stopping" (field job "status")))
        (is (null (field job "ownerSession")))
        (is (null (field job "reported"))))
      (is (string= "requested cancellation of job bash-1" (text result)))
      (is (equal '("superseded") (funcall (getf p :cancels)))))))

(test applies-the-producer-output-limit-to-a-cancellation-acknowledgement
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (p (producer :output-limit-bytes 8)))
    (job-registry-start (jobs-of ctx) (getf p :spec))
    (let ((result (call ctx "job_kill" (list "job_id" "bash-1"))))
      (is (<= (utf8-length (text result)) 8))
      (is (equal '(nil) (funcall (getf p :cancels)))))))

(test applies-the-producer-output-limit-to-a-normalized-cancellation-failure
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (job-registry-start (jobs-of ctx)
                        (getf (producer :output-limit-bytes 64
                                        :cancel (lambda (&optional reason)
                                                  (declare (ignore reason))
                                                  (error (repeat "cancel failed: " 100))))
                              :spec))
    (let ((result (call ctx "job_kill" (list "job_id" "bash-1"))))
      (is (getf result :is-error))
      (is (<= (utf8-length (text result)) 64))
      (is (search "[result truncated]" (text result)))
      (let ((snapshot (job-registry-get (jobs-of ctx) "bash-1")))
        (is (eq :running (job-snapshot-status snapshot)))
        (is (not (job-snapshot-reported snapshot)))))))

(test bounds-single-text-post-policy-while-preserving-structured-policy-results
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (if (not (equal (execution-name exec) "job_kill"))
                      (funcall next)
                      (let ((reason (field (execution-arguments exec) "reason")))
                        (cond ((equal reason "replace")
                               (list :kind :accept
                                     :content (vector (list :type :text
                                                            :text (repeat "r" 1000)))))
                              ((equal reason "block")
                               (list :kind :block
                                     :feedback (vector (list :type :text
                                                             :text (repeat "b" 1000)))))
                              ((equal reason "multi")
                               (list :kind :block
                                     :feedback (vector (list :type :text :text "first")
                                                       (list :type :text :text "second"))))
                              ((equal reason "reasoning")
                               (list :kind :block
                                     :feedback (vector (list :type :reasoning
                                                             :text "policy detail"))))
                              (t (funcall next)))))))
    (dotimes (index 4)
      (job-registry-start (jobs-of ctx)
                          (getf (producer :output-limit-bytes 64) :spec)))
    (let ((replaced (call ctx "job_kill" (list "job_id" "bash-1" "reason" "replace"))))
      (is (not (getf replaced :is-error)))
      (is (<= (utf8-length (text replaced)) 64))
      (is (search "[result truncated]" (text replaced))))
    (let ((blocked (call ctx "job_kill" (list "job_id" "bash-2" "reason" "block"))))
      (is (getf blocked :is-error))
      (is (<= (utf8-length (text blocked)) 64))
      (is (search "[result truncated]" (text blocked))))
    (let ((multi (call ctx "job_kill" (list "job_id" "bash-3" "reason" "multi"))))
      (is (deep-equal-json (vector (list :type :text :text "first")
                                  (list :type :text :text "second"))
                 (getf multi :content))))
    (let ((reasoning (call ctx "job_kill" (list "job_id" "bash-4" "reason" "reasoning"))))
      (is (deep-equal-json (vector (list :type :reasoning :text "policy detail"))
                 (getf reasoning :content))))))

(test reports-an-already-finished-job-without-consuming-its-pending-delta
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (delta "unread tail"))
    (let ((p (producer :read-output (lambda ()
                                      (let ((value delta))
                                        (setf delta "")
                                        value)))))
      (job-registry-start (jobs-of ctx) (getf p :spec))
      (settle-producer p (list :status :completed :detail "exit code: 0"))
      (let ((killed (call ctx "job_kill" (list "job_id" "bash-1"))))
        (is (not (getf killed :is-error)))
        (let* ((value (getf killed :value))
               (job (field value "job")))
          (is (string= "already-finished" (field value "outcome")))
          (is (string= "completed" (field job "status")))
          (is (string= "exit code: 0" (field job "detail"))))
        (is (string= "job bash-1 had already finished [status: completed, exit code: 0]"
                     (text killed)))
        ;; The kill described the job via a non-consuming snapshot: the delta is
        ;; intact.
        (is (string= (nl "unread tail" "[status: completed, exit code: 0]")
                     (text (call ctx "job_output" (list "job_id" "bash-1")))))))))

(test rejects-an-empty-job-id-as-an-errored-result
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (is (getf (call ctx "job_kill" (list "job_id" "")) :is-error))))

;;; ---------------------------------------------------------------------------
;;; tool-owned UI presentation (presentCall)
;;; ---------------------------------------------------------------------------

(test renders-generic-cards-for-all-three-control-tools
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (present (lambda (name) (json-object-field (tool-runtime-get (tools-of ctx) name)
                                                    "present-call"))))
    (is (equal (list :card :generic
                     :title "Read output from background job bash-1"
                     :kind :read :raw-input "bash-1")
               (funcall (funcall present "job_output") (list "job_id" "bash-1"))))
    (is (equal (list :card :generic :title "List background jobs" :kind :read)
               (funcall (funcall present "job_list") +empty-object+)))
    (is (equal (list :card :generic
                     :title "Kill background job subagent-2"
                     :kind :execute :raw-input "subagent-2")
               (funcall (funcall present "job_kill") (list "job_id" "subagent-2"))))))

;;; ---------------------------------------------------------------------------
;;; completion notices across scoped mounts
;;; ---------------------------------------------------------------------------
;;; Two agent presets mounting `tool-jobs' over ONE host registry: each mount
;;; registers its own `onJobDone' listener on the shared service, and settlement
;;; broadcasts to the layers on the owner's scope chain.  Only the mount whose
;;; scope the owner belongs to may deliver the notice.

(test delivers-one-notice-from-the-owning-scope-when-two-mounts-share-the-registry
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    (let* ((key-a (gensym "PRESET-A-"))
           (key-b (gensym "PRESET-B-"))
           (standing-a (create-scope ctx key-a))
           (standing-b (create-scope ctx key-b)))
      (mount-tool-jobs (scope-ctx standing-a))
      (mount-tool-jobs (scope-ctx standing-b))
      ;; The agent joins preset A exactly as `agentPresets.compose' binds it.
      (let* ((agent-scope (create-scope ctx (gensym "AGENT-") :parent key-a))
             (owner (make-instance 'fake-agent
                                   :id "sess-scoped"
                                   :session (session-create "sess-scoped")
                                   :ctx (scope-ctx agent-scope)
                                   :inbox (create-inbox-stub)
                                   :status :running)))
        (register-owner ctx owner)
        ;; No waiter: settlement leaves `reported' false, which is the only path
        ;; that reaches the notice listeners at all.
        (let ((p (producer :owner owner :label "pnpm test")))
          (job-registry-start (jobs-of ctx) (getf p :spec))
          (settle-producer p (list :status :completed :detail "exit code: 0"))
          (is (= 1 (length (fake-injects owner))))
          (is (= 0 (length (fake-followups owner)))))))))

;;; ---------------------------------------------------------------------------
;;; completion notice delivery
;;; ---------------------------------------------------------------------------

(test opens-a-turn-on-an-idle-owner-when-a-job-settles
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner :label "pnpm test")))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed :detail "exit code: 0"))
        (is (= 1 (length (fake-followups owner))))
        (is (= 0 (length (fake-injects owner))))))))

(test never-wakes-an-idle-owner-under-quiet-delivery
  (let* ((handles (setup (list :completion-delivery :quiet)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed))
        (is (= 1 (length (fake-injects owner))))
        (is (= 0 (length (fake-followups owner))))))))

(test degrades-to-injection-once-the-consecutive-wake-budget-is-spent
  (let* ((handles (setup (list :max-consecutive-wakes 2)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (settle-tasks ctx owner 3)
      ;; A woken turn that starts another job is the self-exciting case: the
      ;; budget stops the chain, and the notice still reaches the inbox.
      (is (= 2 (length (fake-followups owner))))
      (is (= 1 (length (fake-injects owner)))))))

(test restores-the-wake-budget-when-the-owner-claims-a-user-message
  (let* ((handles (setup (list :max-consecutive-wakes 1)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (settle-tasks ctx owner 2)
      (is (= 1 (length (fake-followups owner))))
      (emit-agent-event ctx owner 'agent/inbox/claimed
                        (list :message (eikonal.harness.native.llm:create-user-message
                                        (vector (list :type :text :text "carry on"))
                                        (list :kind :user))
                              :turn 1))
      (settle-tasks ctx owner 1)
      (is (= 2 (length (fake-followups owner)))))))

(test neither-wakes-nor-injects-into-an-owner-its-own-teardown-is-draining
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (register-owner ctx owner)
      (let ((completion (make-job-completion)))
        (job-registry-start
         (jobs-of ctx)
         (list :kind "bash" :label "sleep 60" :owner owner
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (job-completion-settle completion (list :status :killed)))
                            :done completion))))
        ;; Disposal cancels and settles the owned job.  Waking here would spend a
        ;; model request on an agent the host is destroying.
        (dispose-agent-scope owner-fiber)
        (is (= 0 (length (fake-followups owner))))
        (is (= 0 (length (fake-injects owner))))))))

(test neither-wakes-nor-injects-when-the-teardown-cancel-itself-threw
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (*warnings* '()))
    (capture-logger-warnings ctx)
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (register-owner ctx owner)
      (let ((completion (make-job-completion)))
        (job-registry-start
         (jobs-of ctx)
         (list :kind "bash" :label "broken producer" :owner owner
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (error "cancel boom"))
                            :done completion))))
        ;; The registry force-fails the record instead of deadlocking.  That path
        ;; settles the job too, so it must claim the report as the ordinary
        ;; teardown cancel does.
        (dispose-agent-scope owner-fiber)
        (is (warned-about-p "work may be orphaned"))
        (is (= 0 (length (fake-followups owner))))
        (is (= 0 (length (fake-injects owner))))))))

(test keeps-the-budget-spent-when-the-owner-only-claims-plugin-notices
  (let* ((handles (setup (list :max-consecutive-wakes 1)))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (settle-tasks ctx owner 1)
      (emit-agent-event ctx owner 'agent/inbox/claimed
                        (list :message (eikonal.harness.native.llm:create-user-message
                                        (vector (list :type :text
                                                      :text "background job bash-1 finished"))
                                        (list :kind :tool-jobs
                                              :form :notice :summary "bash"))
                              :turn 1))
      (settle-tasks ctx owner 1)
      (is (= 1 (length (fake-followups owner)))))))

;;; ---------------------------------------------------------------------------
;;; delivery lane and the durable turn boundary
;;; ---------------------------------------------------------------------------
;;;
;;; AGENT-STATUS is a live read of the phase, and a completion can land in a window
;;; where it says `idle' although the session's last `turn/start' is still open.
;;; Opening a turn then strands the one that is already there (the 2026-10-23
;;; eikonal session).  These two cases pin that the durable boundary wins.

(test injects-rather-than-opens-a-turn-while-the-session-turn-is-open
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-open" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (session-append (agent-session owner) :turn/start (list :turn 7))
      (let ((p (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed))
        ;; Idle phase but an unclosed turn: the notice belongs to that turn's next
        ;; step, so no second turn boundary may be opened.
        (is (eq :idle (agent-status owner)))
        (is (= 1 (length (fake-injects owner))))
        (is (= 0 (length (fake-followups owner))))))))

(test opens-a-turn-once-the-session-turn-has-closed
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-closed" :status :idle)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (session-append (agent-session owner) :turn/start (list :turn 7))
      (session-append (agent-session owner) :turn/end
                      (list :turn 7 :reason (list :kind :completed)))
      (let ((p (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed))
        ;; The boundary is closed, so the idle lane still opens a turn.
        (is (= 0 (length (fake-injects owner))))
        (is (= 1 (length (fake-followups owner))))))))

;;; ---------------------------------------------------------------------------
;;; completion notices
;;; ---------------------------------------------------------------------------

(test injects-a-notice-into-the-owning-agent-when-an-unreported-job-settles
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner :label "pnpm test")))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed :detail "exit code: 0"))
        (is (= 1 (length (fake-injects owner))))
        (let* ((message (first (fake-injects owner)))
               (source (getf message :source)))
          (is (stringp (getf message :id)))
          (is (eq :user (getf message :role)))
          (is (deep-equal-json (vector (list :type :text
                                   :text (concatenate
                                          'string
                                          "background job bash-1 (bash: pnpm test) finished "
                                          "[status: completed, exit code: 0]. "
                                          "No new output.")))
                     (getf message :content)))
          (is (eq :tool-jobs (getf source :kind)))
          (is (eq :notice (getf source :form)))
          (is (string= "bash pnpm test [status: completed, exit code: 0]"
                       (getf source :summary))))))))

(test refuses-a-fractional-or-negative-inline-budget-at-load
  (dolist (value (list -1 1.5))
    (let* ((ctx (bare-context))
           (fiber (mount-tool-jobs ctx
                                   (list :inline-output-bytes value))))
      (is (eq :failed (fiber-state fiber)))
      ;; The schema refuses a negative count and the cross-field check refuses a
      ;; fraction; both name the field.
      (let ((message (string-downcase
                      (handler-case (progn (fiber-await fiber) "")
                        (error (condition) (princ-to-string condition))))))
        (is (or (search "inlineoutputbytes" message)
                (search "inline-output-bytes" message)))))))

(test inlines-unread-output-and-claims-it-so-job-output-does-not-repeat-it
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let* ((chunks (list "hello" ""))
             (p (producer :owner owner
                          :read-output (lambda () (if chunks (pop chunks) ""))))
             (id (job-registry-start (jobs-of ctx) (getf p :spec))))
        (settle-producer p (list :status :completed :detail "exit code: 0"))
        (let* ((message (first (fake-injects owner)))
               (notice (getf (aref (getf message :content) 0) :text)))
          (is (search "finished [status: completed, exit code: 0]. Output:" notice))
          (is (search "hello" notice))
          (is (not (search "job_output" notice))))
        ;; The notice carried it, so nothing is left for the read to repeat.
        (is (equal "" (job-read-text (job-registry-read (jobs-of ctx) id owner))))))))

(test leaves-output-for-job-output-when-it-does-not-fit-inline
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let* ((chunks (list (repeat "y" 4096) ""))
             (p (producer :owner owner
                          :read-output (lambda () (if chunks (pop chunks) ""))))
             (id (job-registry-start (jobs-of ctx) (getf p :spec))))
        (settle-producer p (list :status :completed :detail "exit code: 0"))
        (let* ((message (first (fake-injects owner)))
               (notice (getf (aref (getf message :content) 0) :text)))
          ;; Too large to inline: the collection line stands in, unbounded caller
          ;; text stays out of the notice.
          (is (search "Read its output with job_output." notice))
          (is (null (search "yyyy" notice))))
        ;; The peeked-but-not-inlined output is still readable.
        (is (search "yyyy" (job-read-text (job-registry-read (jobs-of ctx) id owner))))))))

(test preserves-job-ids-and-collection-guidance-in-bounded-completion-notices
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((first (producer :owner owner :kind "subagent"
                             :label (repeat "x" 1000) :output-limit-bytes 61)))
        (job-registry-start (jobs-of ctx) (getf first :spec))
        (settle-producer first (list :status :completed :detail (repeat "d" 1000)))
        (let* ((message (first (fake-injects owner)))
               (source (getf message :source)))
          (is (deep-equal-json (vector (list :type :text
                                   :text (nl "background job subagent-1" "Done; job_output.")))
                     (getf message :content)))
          ;; The label and status detail are unbounded caller text, so the durable
          ;; one-line account caps itself.
          (is (string= (concatenate 'string "subagent " (repeat "x" 110) "…")
                       (getf source :summary)))))
      (let ((second (producer :owner owner :kind "subagent"
                              :label (repeat "x" 1000) :output-limit-bytes 80)))
        (job-registry-start (jobs-of ctx) (getf second :spec))
        (settle-producer second (list :status :completed :detail (repeat "d" 1000)))
        (let* ((message (second (fake-injects owner)))
               (notice (getf (aref (getf message :content) 0) :text)))
          (is (<= (utf8-length notice) 80))
          (is (search "background job subagent-2 (subagent: xxxx" notice))
          (is (search (concatenate 'string "[notice truncated]"
                                   (string #\Newline) "Done; job_output.")
                      notice)))))))

(test keeps-the-complete-pty-job-id-and-collection-action-at-the-minimum-pty-limit
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (dotimes (index 99)
      (let ((prior (producer :kind "pty-send")))
        (job-registry-start (jobs-of ctx) (getf prior :spec))
        (settle-producer prior (list :status :completed))))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((target (producer :owner owner :kind "pty-send"
                              :label (repeat "x" 1000) :output-limit-bytes 64)))
        (job-registry-start (jobs-of ctx) (getf target :spec))
        (settle-producer target (list :status :completed :detail (repeat "d" 1000)))
        (let* ((message (first (fake-injects owner)))
               (notice (getf (aref (getf message :content) 0) :text)))
          (is (<= (utf8-length notice) 64))
          (is (string= (nl "background job pty-send-100" "[notice truncated]" "Done; job_output.")
                       notice)))))))

(test reserves-the-collection-action-tail-when-a-producer-supplies-a-smaller-budget
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((tiny (producer :owner owner :kind "pty-send"
                            :label (repeat "x" 100) :output-limit-bytes 8))
            (short (producer :owner owner :kind "pty-send"
                             :label (repeat "x" 100) :output-limit-bytes 32)))
        (job-registry-start (jobs-of ctx) (getf tiny :spec))
        (job-registry-start (jobs-of ctx) (getf short :spec))
        (settle-producer tiny (list :status :completed))
        (settle-producer short (list :status :completed))
        (let* ((tiny-notice (getf (aref (getf (first (fake-injects owner)) :content) 0) :text))
               (short-notice (getf (aref (getf (second (fake-injects owner)) :content) 0) :text)))
          (is (<= (utf8-length tiny-notice) 8))
          (is (string= "_output." tiny-notice))
          (is (<= (utf8-length short-notice) 32))
          (is (string= (nl "background job" "Done; job_output.") short-notice)))))))

(test suppresses-the-notice-for-a-job-the-model-already-killed
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (call ctx "job_kill" (list "job_id" "bash-1") owner)
        (settle-producer p (list :status :killed))
        (is (= 0 (length (fake-injects owner))))))))

(test suppresses-the-notice-when-a-wait-returned-the-terminal-state
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner :kind "subagent")))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (multiple-value-bind (box thread)
            (run-async (lambda ()
                         (call ctx "job_output"
                               (list "job_id" "subagent-1" "wait" t) owner)))
          (await-waiter ctx "subagent-1")
          (settle-producer p (list :status :completed :output "answer"))
          (multiple-value-bind (value condition) (await-async box thread)
            (is (null condition))
            (is (search "answer" (text value)))))
        (is (= 0 (length (fake-injects owner))))))))

(test drops-the-notice-for-unowned-jobs-without-throwing
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (p (producer)))
    ;; Unowned: settles with nobody to notify — nothing throws.
    (is (not (signals-p (lambda ()
                          (job-registry-start (jobs-of ctx) (getf p :spec))
                          (settle-producer p (list :status :completed))))))))

(test does-not-route-an-old-owner-completion-notice-to-a-same-session-replacement
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (old-owner old-fiber) (spawn-fake ctx "shared")
      (declare (ignore old-fiber))
      (let ((detach (register-owner ctx old-owner))
            (p (producer :owner old-owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (funcall detach)
        (multiple-value-bind (replacement replacement-fiber)
            (spawn-fake ctx "shared")
          (declare (ignore replacement-fiber))
          (register-owner ctx replacement)
          (settle-producer p (list :status :completed))
          ;; Delivery is a plain inject into the exact owner supplied at start.
          (is (= 1 (length (fake-injects old-owner))))
          (is (= 0 (length (fake-injects replacement)))))))))

(test surfaces-an-inject-failure-through-listener-containment
  (let* ((handles (setup))
         (ctx (getf handles :ctx))
         (*warnings* '()))
    (capture-logger-warnings ctx)
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1" :inject-throws t)
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      (let ((p (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p :spec))
        (settle-producer p (list :status :completed))
        ;; The throw escapes the notice listener and is contained (logged) by the
        ;; registry's per-listener containment — visible, not swallowed.
        (is (warned-about-p "unexpected inject bug"))))))

(test keeps-using-the-exact-owner-after-the-agent-registry-is-gone
  (let* ((handles (setup))
         (ctx (getf handles :ctx)))
    (multiple-value-bind (owner owner-fiber) (spawn-fake ctx "sess-1")
      (declare (ignore owner-fiber))
      (register-owner ctx owner)
      ;; Settlement must not depend on a later registry lookup: the exact owner
      ;; supplied at start remains the destination while its own scope is live.
      (let ((p1 (producer :owner owner))
            (p2 (producer :owner owner)))
        (job-registry-start (jobs-of ctx) (getf p1 :spec))
        (job-registry-start (jobs-of ctx) (getf p2 :spec))
        (fiber-dispose (getf handles :agents-fiber))
        (settle-producer p1 (list :status :completed))
        (settle-producer p2 (list :status :failed))
        (is (= 2 (length (fake-injects owner))))))))
