;;;; plugin.lisp --- the loadable `agent-registry' row
;;;;
;;;; The registry is a plain service class, so most compositions construct it with
;;;; explicit arguments.  A row that names a plugin (`:name "agent-registry"', the
;;;; minimal tree's row and every test harness that calls
;;;; `(context-plugin ctx 'agent-registry)') reaches the function plugin below,
;;;; which builds the same object from the surrounding context.  These cases pin
;;;; that path: the provide, the constructor arguments, the turn-boundary unit,
;;;; and the lifetime that unwinds with the plugin's fiber.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(test the-agent-registry-plugin-mounts-and-provides-the-native-registry
  (let* ((ctx (cordis:make-context))
         (fiber (progn
                  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
                  (cordis:context-plugin ctx 'agent-registry))))
    (is (eq :active (cordis:fiber-state fiber)))
    (let ((registry (agents ctx)))
      (is (typep registry 'agent-registry))
      (is (eq (cordis:fiber-ctx fiber) (cordis:service-ctx registry)))
      (is (eq registry (cordis:context-get ctx +agents-service-name+))))))

(test the-plugin-takes-the-turn-boundary-unit-from-the-injected-projections
  ;; The row declares the projection registry as an injection, and the unit it
  ;; registers answers the fold a consumer asks the owning service for.
  (let* ((ctx (cordis:make-context))
         (session (session-create "plugin-boundary")))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (cordis:context-plugin ctx 'agent-registry)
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
  ;; The service owns an effect on the plugin's fiber, so unloading the row is
  ;; what closes and disposes the scope — the same teardown the hosted rule gets
  ;; from DEACTIVATE.
  (let* ((ctx (cordis:make-context))
         (fiber (progn
                  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
                  (cordis:context-plugin ctx 'agent-registry)))
         (registry (agents ctx)))
    (is (eq :active (eikonal.harness.native.agent::%initiator-state registry)))
    (cordis:fiber-dispose fiber)
    (is (eq :disposed (eikonal.harness.native.agent::%initiator-state registry)))
    (is (null (ignore-errors (cordis:context-get ctx +agents-service-name+))))))

(test a-context-without-projections-skips-the-plugin
  ;; The injection is required, as the source service's was: the row waits for
  ;; the projection registry rather than mounting a registry with no turn-boundary
  ;; unit.
  (let ((ctx (cordis:make-context)))
    (let ((fiber (cordis:context-plugin ctx 'agent-registry)))
      (is (not (eq :active (cordis:fiber-state fiber)))))
    (is (null (ignore-errors (cordis:context-get ctx +agents-service-name+))))))
