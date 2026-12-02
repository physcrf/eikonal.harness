;;;; plugin.lisp --- mounting the registry from the surrounding context
;;;;
;;;; The registry is a plain service class, so most compositions construct it with
;;;; explicit arguments.  A row that names the `agent-registry' fixture mounts it
;;;; from the surrounding context through MOUNT-AGENT-REGISTRY, which builds the
;;;; same object with the projections it can see.  These cases pin that path: the
;;;; provide, the constructor arguments, the turn-boundary unit, and the lifetime
;;;; that unwinds with the scope.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(test the-agent-registry-plugin-mounts-and-provides-the-native-registry
  (let* ((ctx (make-context))
         (fiber (progn
                  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
                  (eikonal.harness.util.test-support:mount-test-plugin ctx 'agent-registry))))
    (is (eq :active (fiber-state fiber)))
    (let ((registry (agents ctx)))
      (is (typep registry 'agent-registry))
      (is (eq (fiber-ctx fiber) (service-ctx registry)))
      (is (eq registry (context-get ctx +agents-service-name+))))))

(test the-plugin-takes-the-turn-boundary-unit-from-the-injected-projections
  ;; The mount reads the projection registry from the surrounding context, and
  ;; the unit it registers answers the fold a consumer asks the owning service for.
  (let* ((ctx (make-context))
         (session (session-create "plugin-boundary")))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.util.test-support:mount-test-plugin ctx 'agent-registry)
    (let ((registry (agents ctx)))
      (is (not (null registry)))
      (is (not (null (eikonal.harness.native.agent::%turn-boundary-handle registry))))
      (session-append session :turn/start (list :turn 3))
      (session-append session :step/start (list :turn 3 :step 2))
      (let ((boundary (agent-registry-turn-boundary-of registry session)))
        (is (eql 3 (getf boundary :last-turn)))
        (is (eql 1 (getf boundary :last-step-start-seq)))
        (is (eq :start (getf (getf boundary :last-step-boundary) :kind)))))))

(test disposing-the-plugin-fiber-disposes-the-initiator-scope
  ;; The service owns its lifecycle effect on the mount scope, so unloading the
  ;; row is what closes and disposes the scope — the same teardown the hosted
  ;; rule gets from DEACTIVATE.
  (let* ((ctx (make-context))
         (fiber (progn
                  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
                  (eikonal.harness.util.test-support:mount-test-plugin ctx 'agent-registry)))
         (registry (agents ctx)))
    (is (eq :active (eikonal.harness.native.agent::%initiator-state registry)))
    (fiber-dispose fiber)
    (is (eq :disposed (eikonal.harness.native.agent::%initiator-state registry)))
    (is (null (ignore-errors (context-get ctx +agents-service-name+))))))

(test a-context-without-projections-mounts-without-the-turn-boundary-unit
  ;; The projection registry is optional, as it is for the constructor: a
  ;; composition that mounts none keeps a registry without the unit, and the
  ;; mount still provides the service.
  (let ((ctx (make-context)))
    (let ((fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'agent-registry)))
      (is (eq :active (fiber-state fiber)))
      (let ((registry (agents ctx)))
        (is (typep registry 'agent-registry))
        (is (null (eikonal.harness.native.agent::%turn-boundary-handle registry)))))))
