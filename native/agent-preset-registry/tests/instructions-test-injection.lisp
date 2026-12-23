;;;; injection.lisp --- the plugin's request injection and inbox synchronization
;;;;
;;;; The request-injection block of agent-instructions.spec.ts, driven through the
;;;; production `agent/pre-step' waterfall over a real session and projection
;;;; registry: the loader's baseline, budget, filesystem, and disposal contracts.
;;;; The durable resume/recovery, compaction re-arming, and dynamic nested-context
;;;; (`tools/result') cases this block also contains are ported in `nested.lisp'
;;;; and `sync.lisp' now that the agent-loop testkit exists.

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test requires-an-explicit-max-bytes-configuration
  ;; A configuration that reaches the schema without `maxBytes' fails the load,
  ;; which is upstream's `z.number().required()' refusal.
  (is (typep (signalled-condition (lambda () (mount (list :dsh-home "/tmp/dsh-home"))))
             'error)))

(test mounts-without-requiring-a-filesystem-provider
  (let ((ctx (mount (list :max-bytes 65536) :fs nil)))
    (is (not (null ctx)))
    (is (null (context-get ctx +fs-service-name+ :strict nil)))))

(test contributes-baseline-instructions-through-durable-injected-history
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (ctx (mount (list :max-bytes 65536 :dsh-home home)))
         (agent (make-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root rules")
    (pre-step ctx agent '() 1)
    (let ((pending (inbox-instructions agent)))
      (is (= 1 (length pending)))
      (let ((message (first pending)))
        (is (eq :agent-instructions (message-source-kind (message-source message))))
        (is (eq t (getf (message-source message) :baseline)))
        (is (search "root rules" (message-text message)))
        (is (search "<system-reminder>" (message-text message)))))))

(test does-not-inject-anything-when-max-bytes-is-zero
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (ctx (mount (list :max-bytes 65536 :dsh-home home)))
         (agent (make-agent root)))
    (declare (ignore ctx))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root rules")
    (let ((zero (mount (list :max-bytes 0 :dsh-home home))))
      (pre-step zero agent '() 1)
      (is (null (inbox-instructions agent))))))

(test enters-the-baseline-right-after-the-claimed-prompt-in-the-first-pre-step
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (ctx (mount (list :max-bytes 65536 :dsh-home home)))
         (agent (make-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root rules")
    ;; The first pre-step queues the baseline because the turn has no claimed
    ;; prompt yet; a second pre-step with a claimed batch folds it in.
    (pre-step ctx agent '() 1)
    (let ((pending (inbox-instructions agent)))
      (is (= 1 (length pending))))
    (let* ((claimed (inbox-instructions agent))
           (decision (pre-step ctx agent claimed 2)))
      (is (eq :enter (getf decision :kind)))
      (is (some (lambda (message) (search "root rules" (message-text message)))
                (coerce (getf decision :messages) 'list))))))

(test enters-a-pending-context-when-a-continuation-pre-step-claims-nothing
  ;; Mid-turn AGENTS.md changes are injected before the next step even when
  ;; there is no new claimed prompt: the upstream toSpliced index is -1 + 1 = 0.
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (ctx (mount (list :max-bytes 65536 :dsh-home home)))
         (agent (make-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root rules")
    ;; The first pre-step queues the baseline because nothing is claimed yet.
    (pre-step ctx agent '() 1)
    (is (= 1 (length (inbox-instructions agent))))
    (let ((decision (pre-step ctx agent '() 2)))
      (is (eq :enter (getf decision :kind)))
      (is (some (lambda (message) (search "root rules" (message-text message)))
                (coerce (getf decision :messages) 'list)))
      (is (null (inbox-instructions agent))))))

(test cleans-up-its-pre-step-listener-when-the-plugin-fiber-is-disposed
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (ctx (make-context)))
    (mount-local-filesystem ctx "/")
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (let* ((fiber (mount-agent-instructions
                   ctx (list :max-bytes 65536 :dsh-home home)))
           (agent (make-agent root)))
      (mkdirs (concatenate 'string root "/.git"))
      (write-file (concatenate 'string root "/AGENTS.md") "root rules")
      (pre-step ctx agent '() 1)
      (is (= 1 (length (inbox-instructions agent))))
      (fiber-dispose fiber)
      (let ((fresh (make-agent root)))
        (pre-step ctx fresh '() 1)
        (is (null (inbox-instructions fresh)))))))
