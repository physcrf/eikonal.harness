;;;; provider.lisp --- the spawn backend's cases
;;;;
;;;; Port of `subagent-spawn-in-process.spec.ts': the provider's declared
;;;; capabilities and inheritance, the fresh child it starts, and the empty
;;;; continuable contribution.
;;;;
;;;; The plugin's metadata assertions are replaced by the native service's
;;;; behavioural ones: mounting registers the provider the runtime serves, a
;;;; configured name replaces the default, disposal withdraws the registration,
;;;; and an unusable configuration is refused before anything registers.

(in-package #:eikonal.harness.native.subagent-spawn-in-process/tests)

(in-suite spawn-suite)

(test the-config-defaults-the-provider-name-to-spawn
  (is (string= +spawn-provider-name+ "spawn"))
  (is (string= "spawn"
               (subagent-spawn-in-process-config-provider-name
                (make-subagent-spawn-in-process-config '()))))
  (is (string= "mine"
               (subagent-spawn-in-process-config-provider-name
                (make-subagent-spawn-in-process-config
                 (list :provider-name "mine"))))))

(test the-config-refuses-a-non-string-provider-name
  (is (typep (signals-condition
              (lambda ()
                (make-subagent-spawn-in-process-config
                 (list :provider-name 5))))
             'config-type-error)))

(test the-provider-declares-every-capability-and-a-fresh-context
  (let ((provider (spawn-provider "spawn")))
    (is (string= "spawn" (subagent-provider-name provider)))
    ;; The capability record is a plist of flags: the seam's assertion predicates
    ;; read it with GETF, so it must have a value for each key, including
    ;; :AGENT-PRESET (false here).
    (let ((capabilities (subagent-provider-capabilities provider)))
      (is (loop for key in '(:agent-options :output-schema :depth-limit
                             :tool-filter :persona)
                always (getf capabilities key)))
      (is (not (getf capabilities :agent-preset))))
    ;; A spawned child never sees the parent conversation.
    (is (not (subagent-provider-inherits-parent-context-p provider)))
    ;; And it serves continuable creation.
    (is (functionp (subagent-provider-prepare-continuable provider)))))

(test a-spawned-child-starts-fresh-even-when-the-parent-has-history
  (let* ((fixture (provider-fixture-for :script (list (text-response "child"))))
         (parent (provider-fixture-parent fixture)))
    ;; The parent's own turn is numbered so the child's first turn cannot be
    ;; mistaken for inherited history.
    (seed-turn parent :turn 7)
    (let* ((run (funcall (subagent-provider-start (spawn-provider "spawn"))
                         (request-for fixture)))
           (child (agent-session (child-of run))))
      (unwind-protect
           (progn
             (is (eq :completed (subagent-result-stop-reason (run-result run))))
             ;; Nothing inherited: the seed boundary is zero and no parent turn appears
             ;; in the child's log.
             (is (= 0 (session-inherited-event-count child)))
             (is (notany (lambda (event)
                           (eql 7 (getf (eikonal.harness.native.session:event-data event) :turn)))
                         (session-events child 0 nil :decode nil))))
        (funcall (eikonal.harness.native.subagent:subagent-run-dispose run))))))

(test the-continuable-contribution-carries-no-seed
  (let* ((fixture (provider-fixture-for :script '())))
    (seed-turn (provider-fixture-parent fixture))
    (is (null (funcall (subagent-provider-prepare-continuable (spawn-provider "spawn"))
                       (request-for fixture))))))

(test a-one-shot-child-runs-its-turn-on-its-own-runner
  (let* ((fixture (provider-fixture-for :script (list (text-response "child"))))
         (run (funcall (subagent-provider-start (spawn-provider "spawn"))
                       (request-for fixture)))
         (child (child-of run))
         (runner (eikonal.harness.native.agent-loop:find-agent-runner child)))
    (unwind-protect
         (progn
           (is (eq :completed (subagent-result-stop-reason (run-result run))))
           (is (not (null runner)))
           (is (eq (scripted-adapter-stream-thread
                    (provider-fixture-adapter fixture))
                   (eikonal.harness.native.agent-loop:agent-runner-thread runner))))
      (funcall (eikonal.harness.native.subagent:subagent-run-dispose run)))))

(test carries-the-parents-turn-budget-to-the-one-shot-child
  ;; The child's turn runs on another thread, so the parent's dynamic budget
  ;; bindings would otherwise disappear.  It must arrive through the message's
  ;; turn options instead.
  (let* ((fixture (provider-fixture-for :script '()))
         (run (let ((eikonal.harness.native.agent-loop:*turn-max-steps* 0))
                (funcall (subagent-provider-start (spawn-provider "spawn"))
                         (request-for fixture))))
         (child (child-of run))
         (ends (loop for event across (session-events (agent-session child) 0 nil :decode t)
                     when (eq :turn/end
                              (eikonal.harness.native.session:event-type event))
                       collect (getf (eikonal.harness.native.session:event-data event)
                                     :reason))))
    (unwind-protect
         (progn
           (is (equal '((:kind :budget :budget :max-steps :limit 0)) ends))
           (is (eq :error (subagent-result-stop-reason (run-result run)))))
      (funcall (eikonal.harness.native.subagent:subagent-run-dispose run)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(test the-service-registers-and-withdraws-the-provider
  "Mounting the native service makes the runtime serve the spawn provider."
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx)))
    (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+)))
    (let ((fiber (mount-spawn-in-process ctx)))
      (let ((provider (subagent-runtime-get-provider runtime +spawn-provider-name+)))
        (is (subagent-provider-p provider))
        (is (string= +spawn-provider-name+ (subagent-provider-name provider)))
        (is (not (subagent-provider-inherits-parent-context-p provider))))
      ;; Disposing the mounting plugin stops the service, and the registration's
      ;; disposer withdraws the provider the runtime was serving.
      (host:fiber-dispose fiber)
      (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+))))))

(test the-service-registers-under-the-configured-name
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx)))
    (let ((fiber (mount-spawn-in-process ctx (list :provider-name "in-process-spawn"))))
      (is (not (null (subagent-runtime-get-provider runtime "in-process-spawn"))))
      (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+)))
      (host:fiber-dispose fiber))))
