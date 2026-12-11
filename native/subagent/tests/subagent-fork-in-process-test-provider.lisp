;;;; provider.lisp --- the fork backend's cases
;;;;
;;;; Port of `subagent-fork-in-process.spec.ts' and the `inheritance' spec's
;;;; fork half: the completed-turn prefix rule, the seeded child it starts, the
;;;; fresh child a parent without a completed turn gets, and the continuable
;;;; contribution that captures its prefix once.
;;;;
;;;; The plugin's metadata assertions are replaced by the native service's
;;;; behavioural ones: mounting registers the provider the runtime serves, a
;;;; configured name replaces the default, disposal withdraws the registration,
;;;; and an unusable configuration is refused before anything registers.

(in-package #:eikonal.harness.native.subagent-fork-in-process/tests)

(in-suite fork-suite)

(test the-config-defaults-the-provider-name-to-fork
  (is (string= +fork-provider-name+ "fork"))
  (is (string= "fork" (getf (validate-config '()) :provider-name))))

(test validate-config-refuses-a-non-string-provider-name
  (is (null (nth-value 1 (validate-config '()))))
  (is (not (null (nth-value 1 (validate-config (list :provider-name 5)))))))

(test the-provider-declares-every-capability-and-inheritance
  (let ((provider (fork-provider "fork")))
    (is (string= "fork" (subagent-provider-name provider)))
    (let ((capabilities (subagent-provider-capabilities provider)))
      (is (loop for key in '(:agent-options :output-schema :depth-limit
                             :tool-filter :persona)
                always (getf capabilities key)))
      (is (not (getf capabilities :agent-preset))))
    ;; A forked child IS seeded with the parent's completed-turn prefix.
    (is (subagent-provider-inherits-parent-context-p provider))
    (is (functionp (subagent-provider-prepare-continuable provider)))))

(test the-completed-turn-prefix-ends-at-the-last-turn-end
  (let* ((fixture (provider-fixture-for :script '()))
         (parent (provider-fixture-parent fixture))
         (session (agent-session parent)))
    ;; No completed turn yet: nothing to inherit.
    (is (= 0 (length (completed-turn-prefix parent))))
    (seed-turn parent :turn 1)
    (let ((after-one (length (completed-turn-prefix parent))))
      (is (plusp after-one))
      ;; An in-flight turn is unbalanced and cannot be a seed: the prefix stops
      ;; at the last completed turn.
      (eikonal.harness.native.session:session-append session :turn/start (list :turn 2))
      (is (= after-one (length (completed-turn-prefix parent))))
      ;; A second completed turn extends it, and the prefix still ends on a
      ;; `turn/end`.
      (eikonal.harness.native.session:session-append session :turn/end
                                       (list :turn 2 :reason (list :kind :completed)))
      (let ((prefix (completed-turn-prefix parent)))
        (is (> (length prefix) after-one))
        (is (eq :turn/end
                (eikonal.harness.native.session:event-type (aref prefix (1- (length prefix))))))))))

(test a-forked-child-inherits-the-completed-turn-prefix
  (let* ((fixture (provider-fixture-for :script (list (text-response "child"))))
         (parent (provider-fixture-parent fixture)))
    (seed-turn parent :turn 1)
    (let* ((prefix (completed-turn-prefix parent))
           (run (funcall (subagent-provider-start (fork-provider "fork"))
                         (request-for fixture)))
           (child (agent-session (child-of run)))
           (events (session-events child 0 nil :decode nil)))
      (is (eq :completed (subagent-result-stop-reason (run-result run))))
      (is (= (length prefix) (session-inherited-event-count child)))
      ;; The child's log begins with that prefix, event for event.
      (is (>= (length events) (length prefix)))
      (is (every (lambda (index)
                   (and (eq (eikonal.harness.native.session:event-type (aref events index))
                            (eikonal.harness.native.session:event-type (aref prefix index)))
                        (= (eikonal.harness.native.session:event-seq (aref events index))
                           (eikonal.harness.native.session:event-seq (aref prefix index)))))
                 (loop for index from 0 below (length prefix) collect index))))))

(test a-fork-with-no-completed-turn-starts-fresh
  ;; An empty seed is equivalent to a fresh child, so the backend omits it and the
  ;; session is left unseeded rather than marked seeded for nothing.
  (let* ((fixture (provider-fixture-for :script (list (text-response "child"))))
         (run (funcall (subagent-provider-start (fork-provider "fork"))
                       (request-for fixture))))
    (is (= 0 (session-inherited-event-count (agent-session (child-of run)))))
    (is (eq :completed (subagent-result-stop-reason (run-result run))))))

(test the-continuable-contribution-captures-the-prefix-once
  (let* ((fixture (provider-fixture-for :script '()))
         (parent (provider-fixture-parent fixture)))
    (seed-turn parent :turn 1)
    (let* ((provider (fork-provider "fork"))
           (spec (funcall (subagent-provider-prepare-continuable provider)
                          (request-for fixture)))
           (captured (length (getf spec :seed))))
      (is (plusp captured))
      ;; The prefix is captured at creation: a later parent turn does not extend
      ;; the contribution that was already handed over.
      (seed-turn parent :turn 2)
      (is (> (length (completed-turn-prefix parent)) captured))
      (is (= captured (length (getf spec :seed)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(test the-service-registers-and-withdraws-the-provider
  "Mounting the native service makes the runtime serve the fork provider."
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx)))
    (is (null (subagent-runtime-get-provider runtime +fork-provider-name+)))
    (let ((fiber (mount-fork-in-process ctx)))
      (let ((provider (subagent-runtime-get-provider runtime +fork-provider-name+)))
        (is (subagent-provider-p provider))
        (is (string= +fork-provider-name+ (subagent-provider-name provider)))
        (is (subagent-provider-inherits-parent-context-p provider)))
      ;; Disposing the mounting plugin stops the service, and the registration's
      ;; disposer withdraws the provider the runtime was serving.
      (host:fiber-dispose fiber)
      (is (null (subagent-runtime-get-provider runtime +fork-provider-name+))))))

(test the-service-registers-under-the-configured-name
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx)))
    (let ((fiber (mount-fork-in-process ctx (list :provider-name "in-process-fork"))))
      (is (not (null (subagent-runtime-get-provider runtime "in-process-fork"))))
      (is (null (subagent-runtime-get-provider runtime +fork-provider-name+)))
      (host:fiber-dispose fiber))))

(test activate-refuses-an-unusable-configuration
  "An unusable configuration is refused before a provider registers."
  (let* ((fixture (provider-fixture-for :script '()))
         (ctx (provider-fixture-ctx fixture))
         (runtime (runtime-of ctx))
         (service (make-subagent-fork-in-process-service
                   :runtime runtime
                   :configuration (list :provider-name 5))))
    (is (typep (signals-condition (lambda () (activate service)))
               'validation-error))
    (is (null (subagent-runtime-get-provider runtime +fork-provider-name+)))))
