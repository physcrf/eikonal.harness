;;;; jobs.lisp --- the registry's behavior suite
;;;;
;;;; Port of `jobs/jobs-local/tests/jobs.spec.ts'.  Every case keeps its upstream
;;;; name where the port can state the same fact; the adaptations are:
;;;;
;;;;   * settlement is synchronous, so the upstream `await tick()' after settling a
;;;;     producer has no counterpart (see SUITE.LISP's header);
;;;;   * a wait that must be IN FLIGHT runs on a helper thread, because a Common
;;;;     Lisp `wait' blocks (see RUN-ASYNC);
;;;;   * the `SessionId' brand case is a type-level assertion upstream and states
;;;;     the runtime fact here — the owner session on a snapshot is the agent's id;
;;;;   * the "onJobDone listener rejected" case has no synchronous counterpart (a
;;;;     listener returns no promise here), so its containment is asserted through
;;;;     the throwing-listener case, which is the one path a listener failure takes;
;;;;   * logger warnings are not spied on: the port's containment is asserted by the
;;;;     listener that still runs afterwards, which is the observable consequence;
;;;;   * the source's invalid-config case asserted a failed plugin load, which is
;;;;     now a failed hosted-row load through NATIVE-CONTEXT-PLUGIN — same
;;;;     boundary, same construction-time refusal;
;;;;   * the source's framework-metadata assertion on the jobs fiber's `jobs
;;;;     teardown' effect label is dropped, because a native service has no Cordis
;;;;     fiber and teardown is its DEACTIVATE.  Its claim is covered behaviorally:
;;;;     the registry still resolves and still serves new work across owner
;;;;     disposal.
;;;;
;;;; One upstream case is not ported, and it is recorded here rather than silently
;;;; dropped: `jobs-local through a real Loader composition' mounts the provider
;;;; through Cordis' Loader over a written `cordis.yml' and asserts the row's
;;;; config is applied.  Two facts keep it out of this suite.  The port's
;;;; `cordis-include' reads no YAML (LOG.MD §4.3 records that `settings-file' has
;;;; no YAML, and the include family shares that reader), so the file-driven row
;;;; cannot be written; and the port's loader mounts an entry inside an isolation
;;;; realm whose `jobs' service is not visible from the root context the case reads,
;;;; which the seam's own suite does not reproduce either.  Every fact the case
;;;; asserts — the provider-owned admission config taking effect — is covered by the
;;;; `rejects-invalid-…-config', `defaults-each-owner-bucket-…', and
;;;; `accepts-the-largest-safe-integer-limit' cases above.

(in-package #:eikonal.harness.native.jobs-local/tests)

(in-suite jobs-local-suite)

(defun owner-cleanup-effects (owner)
  "The `jobs.ownerCleanup()' effects attached to OWNER's own scope."
  (remove-if-not (lambda (meta)
                   (equal "jobs.ownerCleanup()" (cordis:effect-meta-label meta)))
                 (cordis:fiber-get-effects (cordis:context-fiber (agent-ctx owner)))))

;;; ---------------------------------------------------------------------------
;;; LocalJobRegistry.start
;;; ---------------------------------------------------------------------------

(test preserves-the-owner-session-identity-on-public-snapshots
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (owner (stub-agent ctx "owner")))
    (register-agent ctx owner)
    (job-registry-start jobs (getf (producer :owner owner) :spec))
    (is (equal "owner" (job-snapshot-owner-session (first (job-registry-list jobs owner)))))))

(test refuses-to-register-while-no-job-controller-serves-the-owner
  (let* ((ctx (cordis:make-context))
         (jobs (plug ctx 'local-job-registry)))
    (declare (ignore jobs))
    (is (signalled-with
         "background jobs unavailable: no job controller serves this agent (load @deepseek-ai/dsh-tool-jobs in its composition)"
         (lambda () (job-registry-start (registry-of ctx)
                                        (getf (producer) :spec)))))))

(test refuses-an-owner-whose-own-composition-attaches-no-controller
  (let* ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    ;; Two standing preset mounts over one registry; only the first loads the job
    ;; controls.  The second must not inherit the first's open gate.
    (let* ((with-controls (create-scope ctx (gensym "PRESET-")))
           (without-controls (create-scope ctx (gensym "PRESET-"))))
      (attach-controller-in (scope-ctx with-controls))
      (multiple-value-bind (served served-fiber)
          (stub-agent ctx "served" (scope-of (scope-ctx with-controls)))
        (declare (ignore served-fiber))
        (multiple-value-bind (unserved unserved-fiber)
            (stub-agent ctx "unserved" (scope-of (scope-ctx without-controls)))
          (declare (ignore unserved-fiber))
          (register-agent ctx served)
          (register-agent ctx unserved)
          (is (not (signals-p (lambda ()
                                (job-registry-start (registry-of ctx)
                                                    (getf (producer :owner served) :spec))))))
          (is (signalled-with "no job controller serves this agent"
                              (lambda ()
                                (job-registry-start (registry-of ctx)
                                                    (getf (producer :owner unserved) :spec)))))
          ;; An unowned producer has no chain to walk, so only a global controller
          ;; serves it.
          (is (signalled-with "no job controller serves this agent"
                              (lambda ()
                                (job-registry-start (registry-of ctx)
                                                    (getf (producer) :spec))))))))))

(test lets-a-controller-attached-without-a-scope-serve-every-owner
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    (attach-controller-in ctx)
    (multiple-value-bind (scoped fiber) (stub-agent ctx "scoped" (scope-of (scope-ctx (create-scope ctx (gensym)))))
      (declare (ignore fiber))
      (register-agent ctx scoped)
      (is (not (signals-p (lambda ()
                            (job-registry-start (registry-of ctx)
                                                (getf (producer :owner scoped) :spec))))))
      (is (not (signals-p (lambda ()
                            (job-registry-start (registry-of ctx)
                                                (getf (producer) :spec)))))))))

(test rejects-an-empty-kind-empty-label-and-invalid-output-limit
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (is (signalled-with "invalid job kind"
                        (lambda () (job-registry-start jobs (getf (producer :kind "") :spec)))))
    (is (typep (signalled-condition
                (lambda () (job-registry-start jobs (getf (producer :kind "") :spec))))
               'empty-job-kind-error))
    (is (signalled-with "invalid job label"
                        (lambda () (job-registry-start jobs (getf (producer :label "") :spec)))))
    (is (signalled-with "outputLimitBytes"
                        (lambda () (job-registry-start jobs
                                                       (getf (producer :output-limit-bytes 0) :spec)))))))

(test rejects-invalid-max-concurrent-jobs-per-owner-config
  ;; The configuration is a constructor argument now, so a refused value must
  ;; fail the hosted-row load the way the source's schema validator failed the
  ;; plugin load: the adapter constructs the class through the rule and the
  ;; failed activation is what `fiber-await' re-signals.
  (dolist (limit (list 0 -1 3/2
                       (sb-kernel:make-double-float #x7ff80000 0)
                       sb-ext:double-float-positive-infinity
                       (1+ +max-safe-integer+)))
    (let* ((ctx (cordis:make-context))
           (fiber (cordis:context-plugin
                   ctx
                   'eikonal.harness.native.compat:native-context-plugin
                   (list :services (list :local-job-registry)
                         :config (list :max-concurrent-jobs-per-owner limit)
                         :provide (list (cons :local-job-registry
                                              +jobs-service-name+))))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (signals-p (lambda () (cordis:fiber-await fiber)))))))

(test accepts-the-largest-safe-integer-limit
  (let ((ctx (harness (list :max-concurrent-jobs-per-owner +max-safe-integer+))))
    (is (typep (registry-of ctx) 'local-job-registry))
    (is (= +max-safe-integer+ (max-concurrent-jobs-per-owner (registry-of ctx))))))

(test defaults-each-owner-bucket-to-ten-active-jobs
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (live (loop repeat 10 collect (producer))))
    (dolist (job live) (job-registry-start jobs (getf job :spec)))
    (let ((blocked (producer))
          (ran nil))
      (is (signalled-with "background job limit reached for this owner (limit: 10)"
                          (lambda ()
                            (job-registry-start
                             jobs
                             (append (getf blocked :spec)
                                     (list :run (lambda ()
                                                  (setf ran t)
                                                  (funcall (getf (getf blocked :spec) :run)))))))))
      (is (null ran)))
    (dolist (job live) (producer-settle job (list :status :completed)))))

(test rejects-before-producer-start-and-id-allocation-then-admits-after-settlement
  (let* ((ctx (harness (list :max-concurrent-jobs-per-owner 1)))
         (jobs (registry-of ctx))
         (first (producer)))
    (is (equal "bash-1" (job-registry-start jobs (getf first :spec))))
    (let ((blocked (producer))
          (ran nil))
      (is (signalled-with "use job_kill to stop an unneeded job, wait for it to finish, then retry"
                          (lambda ()
                            (job-registry-start
                             jobs
                             (append (getf blocked :spec)
                                     (list :run (lambda ()
                                                  (setf ran t)
                                                  (funcall (getf (getf blocked :spec) :run)))))))))
      (is (null ran))
      (producer-settle first (list :status :completed))
      (is (equal "bash-2" (job-registry-start jobs (getf blocked :spec)))))))

(test keeps-a-stopping-job-in-the-bucket-until-producer-settlement
  (let* ((ctx (harness (list :max-concurrent-jobs-per-owner 1)))
         (jobs (registry-of ctx))
         (first (producer))
         (id (job-registry-start jobs (getf first :spec))))
    (is (eq :requested (job-registry-kill jobs id)))
    (is (signalled-with "(limit: 1)"
                        (lambda () (job-registry-start jobs (getf (producer) :spec)))))
    (producer-settle first (list :status :killed))
    (is (equal "bash-2" (job-registry-start jobs (getf (producer) :spec))))))

(test releases-the-bucket-after-a-terminal-outcome
  (dolist (status '(:completed :killed :failed))
    (let* ((ctx (harness (list :max-concurrent-jobs-per-owner 1)))
           (jobs (registry-of ctx))
           (first (producer)))
      (job-registry-start jobs (getf first :spec))
      (producer-settle first (list :status status))
      (is (not (signals-p (lambda ()
                            (job-registry-start jobs (getf (producer) :spec)))))))))

(test isolates-exact-owners-replacements-and-the-unowned-bucket
  (let* ((ctx (harness (list :max-concurrent-jobs-per-owner 1)))
         (jobs (registry-of ctx)))
    (multiple-value-bind (old-owner old-fiber) (stub-agent ctx "shared-session")
      (let ((detach-old (register-agent ctx old-owner)))
        (let ((old-task (producer :owner old-owner)))
          (job-registry-start jobs (getf old-task :spec))
          (multiple-value-bind (other-owner other-fiber) (stub-agent ctx "other-session")
            (declare (ignore other-fiber))
            (register-agent ctx other-owner)
            (is (not (signals-p (lambda ()
                                  (job-registry-start jobs
                                                      (getf (producer :owner other-owner) :spec))))))
            (funcall detach-old)
            (multiple-value-bind (replacement replacement-fiber)
                (stub-agent ctx "shared-session")
              (declare (ignore replacement-fiber))
              (register-agent ctx replacement)
              (is (not (signals-p (lambda ()
                                    (job-registry-start
                                     jobs (getf (producer :owner replacement) :spec))))))
              (job-registry-start jobs (getf (producer) :spec))
              (is (signalled-with "(limit: 1)"
                                  (lambda () (job-registry-start jobs (getf (producer) :spec)))))
              (is (signalled-with "is not the registered agent instance"
                                  (lambda ()
                                    (job-registry-start jobs
                                                        (getf (producer :owner old-owner) :spec)))))
              (producer-settle old-task (list :status :completed))
              (dispose-agent-scope old-fiber))))))))

(test issues-kind-prefixed-ids-from-per-kind-counters
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (is (equal "bash-1" (job-registry-start jobs (getf (producer) :spec))))
    (is (equal "bash-2" (job-registry-start jobs (getf (producer) :spec))))
    (is (equal "subagent-1"
               (job-registry-start jobs (getf (producer :kind "subagent") :spec))))
    (is (equal "workflow-1"
               (job-registry-start jobs (getf (producer :kind "workflow") :spec))))))

;;; ---------------------------------------------------------------------------
;;; Reads and settlement
;;; ---------------------------------------------------------------------------

(test stream-kinds-read-a-consuming-delta-and-terminal-reads-mark-reported
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (chunks (list "first" "" "rest"))
         (p (producer :read-output (lambda () (if chunks (pop chunks) "")))))
    (let ((id (job-registry-start jobs (getf p :spec))))
      (let ((read (job-registry-read jobs id)))
        (is (equal "first" (job-read-text read)))
        (is (eq :running (job-snapshot-status (job-read-snapshot read))))
        (is (null (job-snapshot-reported (job-read-snapshot read)))))
      (is (equal "" (job-read-text (job-registry-read jobs id))))
      (producer-settle p (list :status :completed :detail "exit code: 0"))
      (let ((read (job-registry-read jobs id)))
        (is (equal "rest" (job-read-text read)))
        (is (eq :completed (job-snapshot-status (job-read-snapshot read))))
        (is (equal "exit code: 0" (job-snapshot-detail (job-read-snapshot read))))
        (is (eq t (job-snapshot-reported (job-read-snapshot read))))
        (is (integerp (job-snapshot-finished-at (job-read-snapshot read))))))))

(test a-peek-drains-the-delta-and-the-next-read-claims-it
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (chunks (list "first" "rest"))
         (p (producer :read-output (lambda () (if chunks (pop chunks) ""))))
         (id (job-registry-start jobs (getf p :spec))))
    ;; Peeking drains the producer once and parks the text; a second peek answers
    ;; the same text instead of consuming again.
    (is (equal "first" (job-registry-peek-output jobs id)))
    (is (equal "first" (job-registry-peek-output jobs id)))
    ;; The reader claims what was peeked rather than seeing it vanish.
    (is (equal "first" (job-read-text (job-registry-read jobs id))))
    (is (equal "rest" (job-read-text (job-registry-read jobs id))))))

(test a-claim-takes-the-peeked-output-so-no-reader-repeats-it
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (chunks (list "delta" ""))
         (p (producer :read-output (lambda () (if chunks (pop chunks) ""))))
         (id (job-registry-start jobs (getf p :spec))))
    (is (equal "delta" (job-registry-peek-output jobs id)))
    (is (equal "delta" (job-registry-claim-peeked-output jobs id)))
    ;; Claimed by the notice, so a later model read starts from the producer again.
    (is (equal "" (job-read-text (job-registry-read jobs id))))
    ;; Claiming with nothing peeked is a delivery decision, not a read.
    (is (equal "" (job-registry-claim-peeked-output jobs id)))))

(test a-peek-of-a-final-output-job-answers-its-outcome
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer :kind "subagent" :label "research job"))
         (id (job-registry-start jobs (getf p :spec))))
    (is (equal "" (job-registry-peek-output jobs id)))
    (producer-settle p (list :status :completed :output "final answer"))
    (is (equal "final answer" (job-registry-peek-output jobs id)))
    ;; The claim takes it, and the outcome stays readable afterwards, which is the
    ;; final-output kind's idempotent contract.
    (is (equal "final answer" (job-registry-claim-peeked-output jobs id)))
    (is (equal "final answer" (job-read-text (job-registry-read jobs id))))))

(test projects-a-producer-owned-model-output-limit-into-reads-and-snapshots
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer :output-limit-bytes 64 :read-output (lambda () "delta")))
         (id (job-registry-start jobs (getf p :spec))))
    (let ((read (job-registry-read jobs id)))
      (is (equal "delta" (job-read-text read)))
      (is (eql 64 (job-snapshot-output-limit-bytes (job-read-snapshot read)))))
    (is (eql 64 (job-snapshot-output-limit-bytes (job-registry-get jobs id))))))

(test final-output-kinds-read-empty-while-live-and-the-outcome-output-once-settled
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer :kind "subagent" :label "research job"))
         (id (job-registry-start jobs (getf p :spec))))
    (let ((read (job-registry-read jobs id)))
      (is (equal "" (job-read-text read)))
      (is (eq :running (job-snapshot-status (job-read-snapshot read)))))
    (producer-settle p (list :status :completed :output "final answer"))
    (is (equal "final answer" (job-read-text (job-registry-read jobs id))))
    (is (equal "final answer" (job-read-text (job-registry-read jobs id))))))

(test a-settled-job-without-output-reads-as-empty-text
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer :kind "subagent"))
         (id (job-registry-start jobs (getf p :spec))))
    (producer-settle p (list :status :failed :detail "max-tokens"))
    (let ((read (job-registry-read jobs id)))
      (is (equal "" (job-read-text read)))
      (is (eq :failed (job-snapshot-status (job-read-snapshot read))))
      (is (equal "max-tokens" (job-snapshot-detail (job-read-snapshot read)))))))

(test throws-for-unknown-job-ids
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (is (signalled-with "unknown job bash-99"
                        (lambda () (job-registry-read jobs "bash-99"))))
    (is (typep (signalled-condition (lambda () (job-registry-read jobs "bash-99")))
               'unknown-job-error))))

(test notifies-onjobdone-once-per-job-with-containment-across-listeners
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore snapshot owner))
                                         (error "listener boom")))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)))
    (let* ((p (producer))
           (id (job-registry-start jobs (getf p :spec))))
      (producer-settle p (list :status :completed :detail "exit code: 0"))
      (is (= 1 (length seen)))
      (is (equal id (job-snapshot-id (first seen))))
      (is (eq :completed (job-snapshot-status (first seen))))
      (is (null (job-snapshot-reported (first seen)))))))

(test contains-a-throwing-onjobdone-listener-without-starving-later-listeners
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore snapshot owner))
                                         (error "async listener boom")))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push (job-snapshot-id snapshot) seen)))
    (let* ((p (producer))
           (id (job-registry-start jobs (getf p :spec))))
      (producer-settle p (list :status :completed))
      (is (equal (list id) seen)))))

(test contains-a-rejected-producers-done-as-a-failed-outcome
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer))
         (id (job-registry-start jobs (getf p :spec))))
    (funcall (getf p :reject) (make-condition 'simple-error :format-control "transport exploded"))
    (let ((snapshot (job-read-snapshot (job-registry-read jobs id))))
      (is (eq :failed (job-snapshot-status snapshot)))
      (is (search "transport exploded" (job-snapshot-detail snapshot))))))

(test unregisters-onjobdone-listeners-with-the-contributing-fiber
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (let ((fiber (cordis:context-inject
                  ctx (list +jobs-service-name+)
                  (lambda (inner config)
                    (declare (ignore config))
                    (job-registry-on-job-done
                     (registry-of inner) inner
                     (lambda (snapshot owner)
                       (declare (ignore owner))
                       (push (job-snapshot-id snapshot) seen)))))))
      (cordis:fiber-dispose fiber))
    ;; The returned disposer detaches too (the non-fiber path).
    (funcall (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                                  (declare (ignore snapshot owner))
                                                  (push "detached" seen))))
    (let ((p (producer)))
      (job-registry-start jobs (getf p :spec))
      (producer-settle p (list :status :completed))
      (is (equal '() seen)))))

;;; ---------------------------------------------------------------------------
;;; kill
;;; ---------------------------------------------------------------------------

(test cancels-a-live-job-with-the-forwarded-reason-and-suppresses-the-notice
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '())
         (p (producer)))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)))
    (let ((id (job-registry-start jobs (getf p :spec))))
      (is (eq :requested (job-registry-kill jobs id nil "no longer needed")))
      (is (equal '("no longer needed") (funcall (getf p :cancels))))
      (let ((snapshot (first (job-registry-list jobs))))
        (is (eq :stopping (job-snapshot-status snapshot)))
        (is (eq t (job-snapshot-reported snapshot))))
      (producer-settle p (list :status :killed))
      ;; The listener still fires, but carries reported: true so the notice path
      ;; suppresses its redundant "finished".
      (is (equal id (job-snapshot-id (first seen))))
      (is (eq :killed (job-snapshot-status (first seen))))
      (is (eq t (job-snapshot-reported (first seen)))))))

(test reports-an-already-finished-job-instead-of-failing
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer))
         (id (job-registry-start jobs (getf p :spec))))
    (producer-settle p (list :status :completed))
    (is (eq :already-finished (job-registry-kill jobs id)))))

(test propagates-a-throwing-producer-cancel-and-leaves-the-job-untouched
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '())
         (broken t))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)))
    (let* ((done (make-job-completion))
           (id (job-registry-start
                jobs
                (list :kind "bash" :label "flaky cancel"
                      :run (lambda ()
                             (list :cancel (lambda (&optional reason)
                                             (declare (ignore reason))
                                             (when broken (error "cancel boom")))
                                   :done done))))))
      (is (signalled-with "cancel boom" (lambda () (job-registry-kill jobs id))))
      ;; The failed kill mutated NOTHING: still running, notice not suppressed, and
      ;; a later (successful) kill still works.
      (let ((snapshot (job-registry-get jobs id)))
        (is (eq :running (job-snapshot-status snapshot)))
        (is (null (job-snapshot-reported snapshot))))
      (job-completion-settle done (list :status :completed))
      (is (null (job-snapshot-reported (first seen))))
      (setf broken nil)
      (is (eq :already-finished (job-registry-kill jobs id))))))

;;; ---------------------------------------------------------------------------
;;; wait
;;; ---------------------------------------------------------------------------

(test resolves-with-the-terminal-snapshot-when-the-job-settles-marked-reported
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '())
         (p (producer)))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)))
    (let* ((id (job-registry-start jobs (getf p :spec)))
           (box-thread (multiple-value-list
                        (run-async (lambda () (job-registry-wait jobs id 5000)))))
           (box (first box-thread))
           (thread (second box-thread)))
      ;; The waiter must be registered before settlement, exactly as the original's
      ;; pending promise is, or the settlement would not suppress the notice.
      (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
      (producer-settle p (list :status :completed :detail "exit code: 0"))
      (multiple-value-bind (snapshot condition) (await-async box thread)
        (declare (ignore condition))
        (is (eq :completed (job-snapshot-status snapshot)))
        (is (eq t (job-snapshot-reported snapshot))))
      ;; A waiting reader claims delivery before completion listeners inspect the
      ;; snapshot.
      (is (eq t (job-snapshot-reported (first seen)))))))

(test returns-the-live-snapshot-on-timeout-without-marking-reported
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (id (job-registry-start jobs (getf (producer) :spec))))
    (let ((snapshot (job-registry-wait jobs id 5)))
      (is (eq :running (job-snapshot-status snapshot)))
      (is (null (job-snapshot-reported snapshot))))))

(test unregisters-timed-out-and-aborted-wait-resolvers-while-the-job-stays-live
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (id (job-registry-start jobs (getf (producer) :spec))))
    (dotimes (index 3)
      ;; The bound is long enough that the wait is observably in flight before it
      ;; times out; a 5 ms bound would race the poll.
      (multiple-value-bind (box thread)
          (run-async (lambda () (job-registry-wait jobs id 200)))
        (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
        (multiple-value-bind (snapshot condition) (await-async box thread)
          (declare (ignore condition))
          (is (eq :running (job-snapshot-status snapshot))))
        (is (= 0 (local-job-registry-wait-resolver-count jobs id)))))
    (let* ((signal (make-abort-signal))
           (holder nil))
      (multiple-value-bind (box thread)
          (run-async (lambda () (job-registry-wait jobs id 5000 nil signal)))
        (setf holder (list box thread)))
      (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
      (abort-signal-abort signal)
      (multiple-value-bind (value condition) (await-async (first holder) (second holder))
        (declare (ignore value))
        (is (typep condition 'wait-aborted-error)))
      (is (= 0 (local-job-registry-wait-resolver-count jobs id)))
      (is (eq :running (job-snapshot-status (job-registry-get jobs id)))))))

(test returns-immediately-for-an-already-finished-job
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (p (producer))
         (id (job-registry-start jobs (getf p :spec))))
    (producer-settle p (list :status :completed))
    (let ((snapshot (job-registry-wait jobs id 5000)))
      (is (eq :completed (job-snapshot-status snapshot)))
      (is (eq t (job-snapshot-reported snapshot))))))

(test rejects-a-non-positive-or-non-finite-timeout
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (id (job-registry-start jobs (getf (producer) :spec))))
    (is (signalled-with "invalid wait timeout" (lambda () (job-registry-wait jobs id 0))))
    (is (signalled-with "invalid wait timeout"
                        (lambda () (job-registry-wait jobs id (sb-kernel:make-double-float
                                                                 #x7ff80000 0)))))))

(test an-aborted-signal-rejects-the-wait-only-and-the-job-stays-alive
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (id (job-registry-start jobs (getf (producer) :spec))))
    (let ((signal (make-abort-signal)))
      (multiple-value-bind (box thread)
          (run-async (lambda () (job-registry-wait jobs id 5000 nil signal)))
        (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
        (abort-signal-abort signal)
        (multiple-value-bind (value condition) (await-async box thread)
          (declare (ignore value))
          (is (typep condition 'wait-aborted-error))))
      (is (eq :running (job-snapshot-status (first (job-registry-list jobs))))))
    (let ((pre-aborted (make-abort-signal)))
      (abort-signal-abort pre-aborted)
      (is (signalled-with "wait aborted"
                          (lambda () (job-registry-wait jobs id 5000 nil pre-aborted)))))))

(test an-abort-that-wins-does-not-swallow-the-notice
  ;; The original races a settlement already queued against an abort in the same
  ;; tick; the synchronous port decides by whichever runs first, and this is the
  ;; ordering where the abort must remove the waiter or the settlement would
  ;; suppress a notice for a reader that receives nothing.
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '())
         (p (producer)))
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)))
    (let* ((id (job-registry-start jobs (getf p :spec)))
           (signal (make-abort-signal)))
      (multiple-value-bind (box thread)
          (run-async (lambda () (job-registry-wait jobs id 5000 nil signal)))
        (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
        (abort-signal-abort signal)
        (multiple-value-bind (value condition) (await-async box thread)
          (declare (ignore value))
          (is (typep condition 'wait-aborted-error))))
      (producer-settle p (list :status :completed :detail "exit code: 0"))
      (is (= 1 (length seen)))
      (is (eq :completed (job-snapshot-status (first seen))))
      (is (null (job-snapshot-reported (first seen)))))))

(test an-abort-landing-after-settlement-still-delivers-the-terminal-snapshot
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (signal (make-abort-signal))
         (seen '()))
    ;; The listener aborts after settlement released this waiter but before its
    ;; continuation ran.  Releasing waiters ahead of the announcement is what makes
    ;; that abort harmless.
    (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                         (declare (ignore owner))
                                         (push snapshot seen)
                                         (abort-signal-abort signal)))
    (let* ((p (producer))
           (id (job-registry-start jobs (getf p :spec))))
      (multiple-value-bind (box thread)
          (run-async (lambda () (job-registry-wait jobs id 5000 nil signal)))
        (is-true (poll-until (lambda () (= 1 (local-job-registry-wait-resolver-count jobs id)))))
        (producer-settle p (list :status :completed :detail "exit code: 0"))
        (multiple-value-bind (snapshot condition) (await-async box thread)
          (declare (ignore condition))
          (is (eq :completed (job-snapshot-status snapshot)))
          (is (eq t (job-snapshot-reported snapshot))))
        ;; Suppression stays honest: the wait delivered.
        (is (eq t (job-snapshot-reported (first seen))))))))

;;; ---------------------------------------------------------------------------
;;; Owner isolation
;;; ---------------------------------------------------------------------------

(test fences-read-kill-and-wait-to-the-owning-session-and-keeps-unowned-open
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (declare (ignore owner-fiber))
      (register-agent ctx owner)
      (multiple-value-bind (other other-fiber) (stub-agent ctx "other")
        (declare (ignore other-fiber))
        (let* ((owned (job-registry-start jobs (getf (producer :owner owner) :spec)))
               (open (job-registry-start jobs (getf (producer) :spec))))
          (is (equal owned (job-snapshot-id (job-read-snapshot (job-registry-read jobs owned owner)))))
          (is (equal open (job-snapshot-id (job-read-snapshot (job-registry-read jobs open other)))))
          (is (signalled-with (format nil "job ~a belongs to another session" owned)
                              (lambda () (job-registry-read jobs owned other))))
          (is (typep (signalled-condition (lambda () (job-registry-kill jobs owned other)))
                     'job-foreign-access-error))
          (is (signalled-with "belongs to another session"
                              (lambda () (job-registry-wait jobs owned 10 other))))
          (is (signalled-with "belongs to another session"
                              (lambda () (job-registry-read jobs owned)))))))))

(test list-shows-only-caller-owned-plus-unowned-jobs
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (alice alice-fiber) (stub-agent ctx "alice")
      (declare (ignore alice-fiber))
      (multiple-value-bind (bob bob-fiber) (stub-agent ctx "bob")
        (declare (ignore bob-fiber))
        (register-agent ctx alice)
        (register-agent ctx bob)
        (let ((alice-task (job-registry-start jobs (getf (producer :owner alice) :spec)))
              (bob-task (job-registry-start jobs (getf (producer :owner bob) :spec)))
              (open-task (job-registry-start jobs (getf (producer :kind "subagent") :spec))))
          (is (equal (list alice-task open-task)
                     (mapcar #'job-snapshot-id (job-registry-list jobs alice))))
          (is (equal (list bob-task open-task)
                     (mapcar #'job-snapshot-id (job-registry-list jobs bob))))
          (is (equal (list open-task)
                     (mapcar #'job-snapshot-id (job-registry-list jobs)))))))))

(test rejects-an-owned-registration-when-no-agent-registry-is-mounted
  (let ((ctx (cordis:make-context)))
    (plug ctx 'local-job-registry)
    (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
    (let* ((jobs (registry-of ctx))
           (ghost (stub-agent ctx "a")))
      (is (signalled-with "background job ownership requires the agent registry"
                          (lambda () (job-registry-start jobs (getf (producer :owner ghost) :spec))))))
    (is (equal '() (job-registry-list (registry-of ctx))))
    (is (equal "bash-1" (job-registry-start (registry-of ctx) (getf (producer) :spec))))))

(test a-failed-owner-cleanup-attach-leaves-the-registry-unchanged
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (ghost ghost-fiber) (stub-agent ctx "ghost")
      ;; Exact-instance validation precedes registry mutation and cleanup attachment.
      (is (signalled-with "is not the registered agent instance"
                          (lambda () (job-registry-start jobs (getf (producer :owner ghost) :spec)))))
      (is (equal '() (job-registry-list jobs ghost)))
      ;; A later valid registration must still attach cleanup for the same object.
      (register-agent ctx ghost)
      (let ((cancels '())
            (done (make-job-completion)))
        (let ((id (job-registry-start
                   jobs
                   (list :kind "bash" :label "after retry" :owner ghost
                         :run (lambda ()
                                (list :cancel (lambda (&optional reason)
                                                (setf cancels (append cancels (list reason)))
                                                (job-completion-settle done (list :status :killed)))
                                      :done done))))))
          (is (equal "bash-1" id)) ; the failed attempt burned no counter
          (dispose-agent-scope ghost-fiber)
          (is (equal '("owner disposed") cancels))
          (is (equal '() (job-registry-list jobs ghost))))))))

(test rejects-a-stale-owner-instance-after-another-agent-reuses-its-id
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (stale-owner stale-fiber) (stub-agent ctx "owner")
      (declare (ignore stale-fiber))
      (let ((unregister-stale (register-agent ctx stale-owner)))
        (funcall unregister-stale)
        (multiple-value-bind (current-owner current-fiber) (stub-agent ctx "owner")
          (register-agent ctx current-owner)
          (let ((current (producer :owner current-owner)))
            (job-registry-start jobs (getf current :spec)) ; attach the current owner's cleanup
            (let ((stale (producer :owner stale-owner))
                  (ran nil))
              (is (signalled-with "is not the registered agent instance"
                                  (lambda ()
                                    (job-registry-start
                                     jobs
                                     (append (getf stale :spec)
                                             (list :run (lambda ()
                                                          (setf ran t)
                                                          (funcall (getf (getf stale :spec) :run)))))))))
              (is (null ran))
              ;; Access is keyed by the unified session id, so a reconnect carrying
              ;; the same identity can observe the current job.
              (is (= 1 (length (job-registry-list jobs stale-owner))))
              (is (= 1 (length (job-registry-list jobs current-owner))))
              (producer-settle current (list :status :completed))
              (dispose-agent-scope current-fiber))))))))

;;; ---------------------------------------------------------------------------
;;; Owner cleanup
;;; ---------------------------------------------------------------------------

(test drains-the-owner-cancelling-live-jobs-and-dropping-snapshots
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      ;; The producer settles only when cancelled — models a child that stops on
      ;; request.
      (let ((cancels '())
            (done (make-job-completion)))
        (job-registry-start
         jobs
         (list :kind "subagent" :label "long research" :owner owner
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (setf cancels (append cancels (list reason)))
                                      (job-completion-settle done (list :status :killed)))
                            :done done))))
        (let ((terminal (producer :owner owner)))
          (job-registry-start jobs (getf terminal :spec))
          (producer-settle terminal (list :status :completed))
          (dispose-agent-scope owner-fiber)
          (is (equal '("owner disposed") cancels))
          (is (equal '() (job-registry-list jobs owner))))))))

(test publishes-the-settled-visible-set-before-announcing-completion
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (declare (ignore owner-fiber))
      (register-agent ctx owner)
      (let ((p (producer :owner owner)))
        (job-registry-start jobs (getf p :spec))
        (let ((order '()))
          (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                                   (declare (ignore owner))
                                                   (setf order (append order (list "changed")))))
          (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                               (declare (ignore snapshot owner))
                                               (setf order (append order (list "done")))))
          (producer-settle p (list :status :completed))
          ;; A completion reporter may open a turn synchronously; the visible set
          ;; must already be published.
          (is (equal '("changed" "done") order)))))))

(test reports-a-teardown-cancelled-record-so-completion-reporters-stay-quiet
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                           (declare (ignore owner))
                                           (push snapshot seen)))
      (let ((done (make-job-completion)))
        (job-registry-start
         jobs
         (list :kind "subagent" :label "long research" :owner owner
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (job-completion-settle done (list :status :killed)))
                            :done done)))))
      ;; Observers still receive the terminal record; the report bit is what keeps a
      ;; notice reporter from addressing an owner being destroyed.
      (dispose-agent-scope owner-fiber)
      (is (= 1 (length seen)))
      (is (eq t (job-snapshot-reported (first seen)))))))

(test attaches-one-cleanup-per-owner-and-drains-all-owned-jobs
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (let ((first (producer :owner owner))
            (second (producer :owner owner)))
        (job-registry-start jobs (getf first :spec))
        (job-registry-start jobs (getf second :spec))
        (producer-settle first (list :status :completed))
        (producer-settle second (list :status :completed))
        (is (= 1 (length (owner-cleanup-effects owner))))
        (dispose-agent-scope owner-fiber)
        (is (equal '() (job-registry-list jobs owner)))))))

(test does-not-let-an-old-scope-cleanup-cancel-a-replacement-job
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (cancels '()))
    (labels ((start (owner label)
               (let ((done (make-job-completion)))
                 (job-registry-start
                  jobs
                  (list :kind "bash" :label label :owner owner
                        :run (lambda ()
                               (list :cancel (lambda (&optional reason)
                                               (declare (ignore reason))
                                               (setf cancels (append cancels (list label)))
                                               (job-completion-settle done (list :status :killed)))
                                     :done done)))))))
      (multiple-value-bind (old-owner old-fiber) (stub-agent ctx "owner")
        (let ((detach-old (register-agent ctx old-owner)))
          (start old-owner "old job")
          (funcall detach-old)
          (multiple-value-bind (replacement replacement-fiber) (stub-agent ctx "owner")
            (register-agent ctx replacement)
            (let ((replacement-id (start replacement "replacement job")))
              (dispose-agent-scope old-fiber)
              (is (equal '("old job") cancels))
              (is (equal (list replacement-id)
                         (mapcar #'job-snapshot-id (job-registry-list jobs replacement))))
              (dispose-agent-scope replacement-fiber)
              (is (equal '("old job" "replacement job") cancels)))))))))

(test registers-owner-cleanup-on-the-agent-scope-rather-than-the-jobs-fiber
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (let ((first (producer :owner owner)))
        (job-registry-start (registry-of ctx) (getf first :spec))
        (is (= 1 (length (owner-cleanup-effects owner))))
        (producer-settle first (list :status :completed))
        ;; The owner cleanup is a registration on the agent's scope, not on the
        ;; jobs service's own fiber: the registry keeps serving new work while the
        ;; owner is still live.
        (is (equal "bash-2"
                   (job-registry-start (registry-of ctx) (getf (producer) :spec))))
        (dispose-agent-scope owner-fiber)
        ;; Only the owner registration is released; the long-lived jobs service
        ;; remains mounted and still serves.
        (is (= 0 (length (owner-cleanup-effects owner))))
        (is (typep (registry-of ctx) 'local-job-registry))
        (is (equal "bash-3"
                   (job-registry-start (registry-of ctx) (getf (producer) :spec))))))))

(test force-fails-a-throwing-teardown-cancel-first-outcome-wins
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (job-registry-on-job-done jobs ctx (lambda (snapshot owner)
                                           (declare (ignore owner))
                                           (push snapshot seen)))
      (let ((done (make-job-completion)))
        (job-registry-start
         jobs
         (list :kind "bash" :label "broken producer" :owner owner
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (error "cancel boom"))
                            :done done))))
        ;; Disposal does not await the producer's done, because the throwing cancel
        ;; force-failed the record.
        (dispose-agent-scope owner-fiber)
        ;; A late producer completion must not replace the failure or notify twice.
        (job-completion-settle done (list :status :completed))
        (is (= 1 (length seen)))
        (is (eq :failed (job-snapshot-status (first seen))))
        (is (search "cancel threw during teardown" (job-snapshot-detail (first seen))))
        (is (equal '() (job-registry-list jobs owner)))))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(test disposal-cancels-live-jobs-awaits-settlement-and-silences-listeners
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (let* ((fiber (plug ctx 'local-job-registry))
           (controller (attach-controller-in ctx))
           (seen '()))
      (declare (ignore controller))
      (job-registry-on-job-done (registry-of ctx) ctx (lambda (snapshot owner)
                                                        (declare (ignore owner))
                                                        (push (job-snapshot-id snapshot) seen)))
      (let ((cancels '())
            (done (make-job-completion)))
        (job-registry-start
         (registry-of ctx)
         (list :kind "bash" :label "sleep 600"
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (setf cancels (append cancels (list reason)))
                                      (job-completion-settle done (list :status :killed)))
                            :done done))))
        (cordis:fiber-dispose fiber)
        (is (equal '("jobs service disposed") cancels))
        ;; The teardown kill settles AFTER the listener registry closed: silent.
        (is (equal '() seen))))))

(test disposal-force-fails-a-throwing-cancel
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (let* ((fiber (plug ctx 'local-job-registry))
           (seen '()))
      (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
      (job-registry-on-job-done (registry-of ctx) ctx (lambda (snapshot owner)
                                                        (declare (ignore owner))
                                                        (push (job-snapshot-id snapshot) seen)))
      (let ((done (make-job-completion)))
        (job-registry-start
         (registry-of ctx)
         (list :kind "bash" :label "broken service job"
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (error "service cancel boom"))
                            :done done))))
        (cordis:fiber-dispose fiber)
        (job-completion-settle done (list :status :completed))
        (is (equal '() seen))))))

(test detaches-owner-effects-from-still-live-agent-scopes-when-the-service-unloads
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (let* ((tasks-fiber (plug ctx 'local-job-registry)))
      (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
      (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
        (declare (ignore owner-fiber))
        (register-agent ctx owner)
        (let ((done (make-job-completion)))
          (job-registry-start
           (registry-of ctx)
           (list :kind "bash" :label "owned work" :owner owner
                 :run (lambda ()
                        (list :cancel (lambda (&optional reason)
                                        (declare (ignore reason))
                                        (job-completion-settle done (list :status :killed)))
                              :done done)))))
        (is (= 1 (length (owner-cleanup-effects owner))))
        (cordis:fiber-dispose tasks-fiber)
        (is (= 0 (length (owner-cleanup-effects owner))))))))

(test drops-a-scoped-layer-when-its-registrations-dispose
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    (let* ((standing (create-scope ctx (gensym "STANDING-")))
           ;; One mount contributes both kinds into the same layer, as `tool-jobs'
           ;; does; unloading it must leave nothing serving the agents that joined it.
           (mount (cordis:context-inject
                   (scope-ctx standing) (list +jobs-service-name+)
                   (lambda (inner config)
                     (declare (ignore config))
                     (job-registry-attach-controller (registry-of inner) inner "tool-jobs")
                     (job-registry-on-job-done (registry-of inner) inner
                                               (lambda (snapshot owner)
                                                 (declare (ignore snapshot owner))
                                                 nil))))))
      (multiple-value-bind (owner owner-fiber)
          (stub-agent ctx "joined" (scope-of (scope-ctx standing)))
        (declare (ignore owner-fiber))
        (register-agent ctx owner)
        (is (not (signals-p (lambda ()
                              (job-registry-start (registry-of ctx)
                                                  (getf (producer :owner owner) :spec))))))
        (cordis:fiber-dispose mount)
        (is (signalled-with "no job controller serves this agent"
                            (lambda ()
                              (job-registry-start (registry-of ctx)
                                                  (getf (producer :owner owner) :spec)))))))))

(test detaching-the-last-controller-re-arms-the-register-fence
  (let ((ctx (cordis:make-context)))
    (plug ctx 'local-job-registry)
    (let ((jobs (registry-of ctx)))
      (let ((detach-a1 (job-registry-attach-controller jobs ctx "a"))
            (detach-a2 (job-registry-attach-controller jobs ctx "a")))
        (let ((fiber (cordis:context-inject
                      ctx (list +jobs-service-name+)
                      (lambda (inner config)
                        (declare (ignore config))
                        (job-registry-attach-controller (registry-of inner) inner "b")))))
          (funcall detach-a1)
          (funcall detach-a1) ; second call of the same disposer is a no-op
          (is (not (signals-p (lambda ()
                                (job-registry-start jobs (getf (producer) :spec))))))
          (funcall detach-a2)
          (is (not (signals-p (lambda ()
                                (job-registry-start jobs (getf (producer) :spec))))))
          (cordis:fiber-dispose fiber)
          (is (signalled-with "no job controller serves this agent"
                              (lambda () (job-registry-start jobs (getf (producer) :spec))))))))))

;;; ---------------------------------------------------------------------------
;;; onJobsChanged
;;; ---------------------------------------------------------------------------

(test jobs-changed-fires-after-registration-the-stopping-transition-and-settlement
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "alice")
      (register-agent ctx owner)
      (let ((seen '()))
        (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                                 (setf seen (append seen (list (and owner (agent-id owner)))))))
        (let ((p (producer :owner owner)))
          (let ((id (job-registry-start jobs (getf p :spec))))
            (is (equal '("alice") seen))
            (is (= 1 (length (job-registry-list jobs owner))))
            (is (eq :requested (job-registry-kill jobs id owner)))
            (is (equal '("alice" "alice") seen))
            (is (eq :stopping (job-snapshot-status (job-registry-get jobs id owner))))
            (producer-settle p (list :status :killed))
            (is (equal '("alice" "alice" "alice") seen))
            (is (eq :killed (job-snapshot-status (job-registry-get jobs id owner))))
            (dispose-agent-scope owner-fiber)))))))

(test jobs-changed-reports-an-unowned-change-as-undefined
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                             (setf seen (append seen (list (and owner (agent-id owner)))))))
    (job-registry-start jobs (getf (producer) :spec))
    (is (equal (list nil) seen))))

(test jobs-changed-announces-owner-disposal-removal-and-stays-silent-without-records
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "alice")
      (multiple-value-bind (bystander bystander-fiber) (stub-agent ctx "bob")
        (register-agent ctx owner)
        (register-agent ctx bystander)
        (let ((p (producer :owner owner)))
          (job-registry-start jobs (getf p :spec))
          (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                                   (setf seen (append seen (list (and owner (agent-id owner)))))))
          (producer-settle p (list :status :completed))
          (is (equal '("alice") seen))
          ;; Disposing an owner with no records changes no visible set.
          (dispose-agent-scope bystander-fiber)
          (is (equal '("alice") seen))
          (dispose-agent-scope owner-fiber)
          (is (equal '("alice" "alice") seen))
          (is (equal '() (job-registry-list jobs owner))))))))

(test jobs-changed-contains-a-throwing-listener
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                             (declare (ignore owner))
                                             (error "observer boom")))
    (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                             (setf seen (append seen (list (and owner (agent-id owner)))))))
    (is (equal "bash-1" (job-registry-start jobs (getf (producer) :spec))))
    (is (equal (list nil) seen))))

(test jobs-changed-unregisters-through-its-disposer-and-with-its-fiber
  (let* ((ctx (harness))
         (jobs (registry-of ctx))
         (seen '()))
    (let ((detach (job-registry-on-jobs-changed jobs ctx (lambda (owner)
                                                           (declare (ignore owner))
                                                           (setf seen (append seen (list 1)))))))
      (let ((fiber (cordis:context-inject
                    ctx (list +jobs-service-name+)
                    (lambda (inner config)
                      (declare (ignore config))
                      (job-registry-on-jobs-changed (registry-of inner) inner
                                                    (lambda (owner)
                                                      (declare (ignore owner))
                                                      (setf seen (append seen (list 2)))))))))
        (job-registry-start jobs (getf (producer) :spec))
        (is (equal '(1 2) seen))
        (funcall detach)
        (funcall detach) ; second call of the same disposer is a no-op
        (job-registry-start jobs (getf (producer) :spec))
        (is (equal '(1 2 2) seen))
        (cordis:fiber-dispose fiber)
        (job-registry-start jobs (getf (producer) :spec))
        (is (equal '(1 2 2) seen))))))

;;; ---------------------------------------------------------------------------
;;; Teardown change notifications
;;; ---------------------------------------------------------------------------

(test announces-the-stopping-transition-during-owner-teardown-before-settlement
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "alice")
      (register-agent ctx owner)
      (let* ((done (make-job-completion))
             (id (job-registry-start
                  jobs
                  (list :kind "bash" :label "sleep 60" :owner owner
                        :run (lambda ()
                               (list :cancel (lambda (&optional reason)
                                               (declare (ignore reason))
                                               nil)
                                     :done done)))))
             (statuses '()))
        (declare (ignore id))
        (job-registry-on-jobs-changed
         jobs ctx
         (lambda (changed)
           (setf statuses
                 (append statuses
                         (list (and changed
                                    (let ((visible (job-registry-list jobs changed)))
                                      (and visible (job-snapshot-status (first visible))))))))))
        ;; A slow producer keeps teardown parked between cancel and settlement; an
        ;; observer must not be left showing `running' for that whole window.
        (multiple-value-bind (box thread) (run-async (lambda () (dispose-agent-scope owner-fiber)))
          (is-true (poll-until (lambda () (= 1 (length statuses)))))
          (is (equal '(:stopping) statuses))
          (job-completion-settle done (list :status :killed))
          (await-async box thread)
          ;; Settlement, then the removal that empties the visible set.
          (is (equal '(:stopping :killed nil) statuses))
          (is (equal '() (job-registry-list jobs owner))))))))

(test announces-the-emptied-set-to-a-listener-registered-outside-this-service
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (let* ((fiber (plug ctx 'local-job-registry))
           (seen '()))
      (job-registry-attach-controller (registry-of ctx) ctx "test-controller")
      (job-registry-on-jobs-changed (registry-of ctx) ctx (lambda (changed)
                                                            (setf seen (append seen (list (and changed (agent-id changed)))))))
      (let ((done (make-job-completion)))
        (job-registry-start
         (registry-of ctx)
         (list :kind "bash" :label "sleep 600"
               :run (lambda ()
                      (list :cancel (lambda (&optional reason)
                                      (declare (ignore reason))
                                      (job-completion-settle done (list :status :killed)))
                            :done done)))))
      (setf seen '())
      (cordis:fiber-dispose fiber)
      ;; stopping (teardown cancel), settlement, then the final empty set.
      (is (equal (list nil nil nil) seen)))))
;;; ---------------------------------------------------------------------------
;;; The live progress line
;;;

(test a-progress-line-is-visible-while-running-and-cleared-at-settlement
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (let* ((p (producer :owner owner))
             (id (job-registry-start jobs (getf p :spec))))
        (is (null (getf (job-registry-get jobs id owner) :progress)))
        (job-registry-update-progress jobs id "3/10 files")
        (is (equal "3/10 files" (getf (job-registry-get jobs id owner) :progress)))
        (producer-settle p (list :status :completed :detail "done"))
        (is (null (getf (job-registry-get jobs id owner) :progress)))
        (is (equal "done" (getf (job-registry-get jobs id owner) :detail)))
        (job-registry-update-progress jobs id "4/10 files")
        (is (null (getf (job-registry-get jobs id owner) :progress)))
        (dispose-agent-scope owner-fiber)))))

;;; ---------------------------------------------------------------------------
;;; The producer face a starter receives
;;;

(test a-starter-that-opts-in-receives-its-id-and-writers
  (let* ((ctx (harness))
         (jobs (registry-of ctx)))
    (multiple-value-bind (owner owner-fiber) (stub-agent ctx "owner")
      (register-agent ctx owner)
      (let* ((seen nil)
             (completion (make-job-completion))
             (spec (list :kind "bash" :label "sleep 1" :owner owner
                         :output-limit-bytes 4096
                         :handle t
                         :run (lambda (handle)
                                (setf seen handle)
                                (list :cancel (lambda (&optional reason)
                                                (declare (ignore reason)))
                                      :done completion)))))
        (let ((id (job-registry-start jobs spec)))
          (is (equal id (getf seen :id)))
          (funcall (getf seen :update-progress) "halfway")
          (is (equal "halfway" (getf (job-registry-get jobs id owner) :progress)))
          ;; Settle before teardown, which would otherwise wait on the producer.
          (job-completion-settle completion (list :status :completed))
          (dispose-agent-scope owner-fiber))))))
