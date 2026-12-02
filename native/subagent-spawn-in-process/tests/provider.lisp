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
  (is (string= "spawn" (getf (validate-config '()) :provider-name)))
  (is (string= "mine" (getf (validate-config (list :provider-name "mine")) :provider-name))))

(test validate-config-refuses-a-non-string-provider-name
  (is (null (nth-value 1 (validate-config '()))))
  (is (not (null (nth-value 1 (validate-config (list :provider-name 5)))))))

(test the-provider-declares-every-capability-and-a-fresh-context
  (let ((provider (spawn-provider "spawn")))
    (is (string= "spawn" (subagent-provider-name provider)))
    ;; The declared set is what the seam's capability assertion reads; the order
    ;; within it is not part of the contract.
    (is (null (set-difference '(:agent-options :output-schema :depth-limit
                                                :tool-filter :persona)
                              (subagent-provider-capabilities provider))))
    (is (null (set-difference (subagent-provider-capabilities provider)
                              '(:agent-options :output-schema :depth-limit
                                               :tool-filter :persona))))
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
      (is (eq :completed (subagent-result-stop-reason (run-result run))))
      ;; Nothing inherited: the seed boundary is zero and no parent turn appears
      ;; in the child's log.
      (is (= 0 (session-inherited-event-count child)))
      (is (notany (lambda (event)
                    (eql 7 (getf (eikonal.harness.native.session:event-data event) :turn)))
                  (session-events child 0 nil :decode nil))))))

(test the-continuable-contribution-carries-no-seed
  (let* ((fixture (provider-fixture-for :script '())))
    (seed-turn (provider-fixture-parent fixture))
    (is (null (funcall (subagent-provider-prepare-continuable (spawn-provider "spawn"))
                       (request-for fixture))))))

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
      (cordis:fiber-dispose fiber)
      (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+))))))

(test the-service-registers-under-the-configured-name
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx)))
    (let ((fiber (mount-spawn-in-process ctx (list :provider-name "in-process-spawn"))))
      (is (not (null (subagent-runtime-get-provider runtime "in-process-spawn"))))
      (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+)))
      (cordis:fiber-dispose fiber))))

(test activate-refuses-an-unusable-configuration
  "An unusable configuration is refused before a provider registers."
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx))
         (service (make-subagent-spawn-in-process-service
                   :runtime runtime
                   :configuration (list :provider-name 5))))
    (is (typep (signals-condition (lambda () (activate service)))
               'cordis:validation-error))
    (is (null (subagent-runtime-get-provider runtime +spawn-provider-name+)))))
