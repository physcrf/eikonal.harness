;;;; bridge.lisp --- the two directions of the legacy protocol bridge
;;;;
;;;; The tree row is not swapped yet, so both spellings are live.  These cases pin
;;;; the three things that make them meet: the shared key and value shapes, a
;;;; native consumer reading the legacy provider the tree still mounts, and a
;;;; legacy consumer reading the native provider the adapter mounts.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(test shares-the-legacy-key-classes-and-structures
  ;; Imported, not copied: each symbol here IS the legacy symbol, and the class or
  ;; structure it names is one type under both spellings.
  (is (eq '+agents-service-name+
          'eikonal.harness.core.agent:+agents-service-name+))
  (is (eq (find-class 'agent)
          (find-class 'eikonal.harness.core.agent:agent)))
  (is (eq (find-class 'inbox)
          (find-class 'eikonal.harness.core.agent:inbox)))
  (is (eq (find-class 'agent-factory)
          (find-class 'eikonal.harness.core.agent:agent-factory)))
  (is (eq (find-class 'agent-error)
          (find-class 'eikonal.harness.core.agent:agent-error)))
  (is (eq (find-class 'consumed-work)
          (find-class 'eikonal.harness.core.agent:consumed-work)))
  (is (eq (find-class 'model-selection-ref)
          (find-class 'eikonal.harness.core.agent:model-selection-ref)))
  (is (eq (find-class 'agent-event-dispatch)
          (find-class 'eikonal.harness.core.agent:agent-event-dispatch)))
  (is (eq +turn-boundary-projection-definition+
          eikonal.harness.core.agent:+turn-boundary-projection-definition+)))

(defun mount-legacy-provider (ctx)
  "Mount the legacy agent-registry plugin over CTX and answer its fiber."
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection
   ctx)
  (cordis:context-plugin ctx 'eikonal.harness.core.agent:agent-registry))

(test a-native-consumer-reads-a-legacy-provider
  ;; The standard driver still mounts the legacy plugin.  A consumer that has
  ;; switched its imports calls the native protocol entry points on that instance,
  ;; and each must reach the same store the legacy functions read.
  (let* ((ctx (cordis:make-context))
         (fiber (mount-legacy-provider ctx)))
    (unwind-protect
         (let ((registry (agents ctx))
               (agent (stub-agent "legacy-provider")))
           (is (typep registry 'eikonal.harness.core.agent:agent-registry))
           (is (eq (cordis:fiber-ctx fiber) (cordis:service-ctx registry)))
           (let ((dispose (agent-registry-register registry ctx agent)))
             (is (eq agent (agent-registry-get registry "legacy-provider")))
             (is (equal (list agent) (agent-registry-list registry)))
             (is (equal (list agent) (agent-registry-roots registry)))
             (is (eq agent
                     (agent-registry-with-initiator
                      registry agent
                      (lambda ()
                        (agent-registry-require-initiator registry)))))
             (funcall dispose))
           (is (null (agent-registry-get registry "legacy-provider"))))
      (cordis:fiber-dispose fiber))))

(test a-legacy-consumer-reads-a-native-provider
  ;; The adapter provides the native instance under the consumer-visible key.  The
  ;; legacy plain functions read the native class's slots, entry structure, and
  ;; initiator variable, so an unconverted caller sees the same registry.
  (let* ((ctx (booted))
         (registry (agents ctx))
         (agent (stub-agent "native-provider")))
    (is (typep registry 'agent-registry))
    (is (eq ctx (cordis:service-ctx registry)))
    (let ((dispose (eikonal.harness.core.agent:agent-registry-register
                    registry ctx agent)))
      (is (eq agent
              (eikonal.harness.core.agent:agent-registry-get
               registry "native-provider")))
      (is (equal (list agent)
                 (eikonal.harness.core.agent:agent-registry-list registry)))
      (is (equal (list agent)
                 (eikonal.harness.core.agent:agent-registry-roots registry)))
      (is (eq agent
              (eikonal.harness.core.agent:agent-registry-with-initiator
               registry agent
               (lambda ()
                 (eikonal.harness.core.agent:agent-registry-require-initiator
                  registry)))))
      (funcall dispose))
    (is (null (eikonal.harness.core.agent:agent-registry-get
               registry "native-provider")))))

(test a-legacy-consumer-reads-the-native-turn-boundary
  ;; The unit is registered by ACTIVATE and read through the shared handle slot, so
  ;; the legacy reader answers the fold the native registry registered.
  (let* ((ctx (booted))
         (registry (agents ctx))
         (session (session-create "native-boundary")))
    (session-append session :turn/start (list :turn 4))
    (session-append session :step/start (list :turn 4 :step 1))
    (let ((boundary
            (eikonal.harness.core.agent:agent-registry-turn-boundary-of
             registry session)))
      (is (eql 4 (getf boundary :last-turn)))
      (is (eql 1 (getf boundary :last-step-start-seq))))))
