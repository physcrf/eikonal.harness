;;;; initiator.lisp --- the process-local initiator scope
;;;;
;;;; Port of tests/agent-initiator.spec.ts, five of its twelve cases.  The seven
;;;; that are not here are all about a returned promise outliving the boundary
;;;; that established it — overlapping await chains, a branded promise whose `then'
;;;; is overridden, a species that blocks observer construction, a cross-realm
;;;; promise, and the drain that separates closing from disposal.  A Common Lisp
;;;; boundary cannot outlive its call, so none of those has a counterpart; see
;;;; log.md for the whole list.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(defun initiator (id)
  "One bare agent identity, which is all an initiator boundary reads."
  (stub-agent id))

(test reports-an-absent-initiator-and-requires-an-active-boundary
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore ctx))
    (let ((registry (agents (cordis:fiber-ctx fiber))))
      (is (null (agent-registry-current-initiator registry)))
      (is (signalled-with "no initiating agent is active"
                          (lambda () (agent-registry-require-initiator registry)))))))

(test preserves-the-exact-synchronous-return-value-of-a-boundary
  (let* ((ctx (booted))
         (registry (agents ctx))
         (agent (initiator "identity"))
         (value (list :result t)))
    (is (eq value (agent-registry-with-initiator registry agent
                                                 (lambda ()
                                                   (is (eq agent (agent-registry-require-initiator registry)))
                                                   value))))
    (is (null (agent-registry-current-initiator registry)))))

(test restores-nested-and-explicitly-cleared-boundaries
  (let* ((ctx (booted))
         (registry (agents ctx))
         (parent (initiator "parent"))
         (child (initiator "child")))
    (agent-registry-with-initiator
     registry parent
     (lambda ()
       (is (eq parent (agent-registry-require-initiator registry)))
       (agent-registry-with-initiator
        registry child
        (lambda () (is (eq child (agent-registry-require-initiator registry)))))
       (is (eq parent (agent-registry-require-initiator registry)))
       (agent-registry-without-initiator
        registry
        (lambda ()
          (is (null (agent-registry-current-initiator registry)))
          (is (signalled-with "no initiating agent is active"
                              (lambda () (agent-registry-require-initiator registry))))))
       (is (eq parent (agent-registry-require-initiator registry)))))
    (is (null (agent-registry-current-initiator registry)))))

(test restores-the-parent-after-a-synchronous-throw
  (let* ((ctx (booted))
         (registry (agents ctx))
         (parent (initiator "parent"))
         (child (initiator "child"))
         (failure (make-condition 'simple-error :format-control "sync failure")))
    (agent-registry-with-initiator
     registry parent
     (lambda ()
       (is (eq failure (signalled-condition
                        (lambda ()
                          (agent-registry-with-initiator registry child
                                                         (lambda () (error failure)))))))
       (is (eq parent (agent-registry-require-initiator registry)))))
    (is (null (agent-registry-current-initiator registry)))))

(test stops-new-boundaries-and-invalidates-retained-references-once-disposed
  (multiple-value-bind (ctx fiber) (boot)
    (let ((registry (agents ctx))
          (agent (initiator "disposed")))
      (is (eq agent (agent-registry-with-initiator registry agent
                                                   (lambda ()
                                                     (agent-registry-require-initiator registry)))))
      (cordis:fiber-dispose fiber)
      (is (signalled-with "agent initiator scope is disposed"
                          (lambda () (agent-registry-with-initiator registry agent (lambda () 1)))))
      (is (signalled-with "agent initiator scope is disposed"
                          (lambda () (agent-registry-without-initiator registry (lambda () 1)))))
      (is (signalled-with "agent initiator scope is disposed"
                          (lambda () (agent-registry-current-initiator registry))))
      (is (signalled-with "agent initiator scope is disposed"
                          (lambda () (agent-registry-require-initiator registry)))))))
