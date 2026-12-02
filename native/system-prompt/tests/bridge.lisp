;;;; bridge.lisp --- the two directions of the legacy protocol bridge
;;;;
;;;; The tree row is not swapped yet, so both spellings are live.  These cases
;;;; pin the three things that make them meet: the shared key and constants, a
;;;; native consumer reading the legacy provider the tree still mounts, and a
;;;; legacy consumer reading the native provider the adapter mounts.

(in-package #:eikonal.harness.native.system-prompt/tests)

(in-suite system-prompt-suite)

(test shares-the-legacy-key-and-deployment-constants
  ;; Imported, not copied: each constant symbol here IS the legacy symbol, and
  ;; its value is the same object the source suite and the tree name.
  (is (eq '+system-prompt-service-name+
          'eikonal.harness.core.system-prompt:+system-prompt-service-name+))
  (is (eq '+persona-prefix-section+
          'eikonal.harness.core.system-prompt:+persona-prefix-section+))
  (is (eq '+persona-suffix-section+
          'eikonal.harness.core.system-prompt:+persona-suffix-section+))
  (is (eq '+tool-order-rest+
          'eikonal.harness.core.system-prompt:+tool-order-rest+))
  (is (eq +system-prompt-service-name+
          'eikonal.harness.core.system-prompt:system-prompt))
  (is (string= +persona-prefix-section+
               eikonal.harness.core.system-prompt:+persona-prefix-section+))
  (is (string= +tool-order-rest+
               eikonal.harness.core.system-prompt:+tool-order-rest+)))

(test a-native-consumer-reads-a-legacy-provider
  ;; The standard driver still mounts the legacy plugin.  A consumer that has
  ;; switched its imports calls the native protocol entry points on that
  ;; instance, and each must dispatch onto the legacy function of the same role.
  (let* ((ctx (make-context))
         (fiber (cordis:context-plugin
                 ctx 'eikonal.harness.core.system-prompt:system-prompt
                 (list :persona-prefix "Legacy {{model}}."))))
    (unwind-protect
         (let ((registry (registry-of ctx)))
           (is (typep registry 'eikonal.harness.core.system-prompt:system-prompt))
           (let ((dispose-variable
                   (system-prompt-variable
                    registry ctx "model"
                    (lambda (context)
                      (declare (ignore context))
                      "legacy-model")))
                 (dispose-section
                   (system-prompt-section
                    registry ctx
                    (list :name "legacy:extra" :order 1 :text "extra"))))
             (unwind-protect
                  (progn
                    (is (string= (joined +identity+ "Legacy legacy-model." "extra")
                                 (render-prompt (assembled ctx))))
                    (is (eql -1000 (system-prompt-get-section-order
                                    registry :harness-identity))))
               (funcall dispose-section)
               (funcall dispose-variable))))
      (cordis:fiber-dispose fiber))))

(test a-legacy-consumer-reads-a-native-provider
  ;; The adapter provides the native instance under the consumer-visible key.
  ;; The legacy plain functions read the native class's slots and the shared
  ;; layer store, so an unconverted caller sees the same registrations.
  (let* ((ctx (make-context))
         (configuration (list :persona-prefix "Native {{model}}.")))
    (multiple-value-bind (service fiber)
        (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
         ctx :configuration configuration)
      (declare (ignore service))
      (unwind-protect
           (let ((registry (registry-of ctx)))
             (is (typep registry 'system-prompt))
             (is (eq ctx (cordis:service-ctx registry)))
             (is (string= "Native {{model}}."
                          (getf (cordis:service-config registry) :persona-prefix)))
             (eikonal.harness.core.system-prompt:system-prompt-variable
              registry ctx "model"
              (lambda (context)
                (declare (ignore context))
                "native-model"))
             (let ((dispose
                     (eikonal.harness.core.system-prompt:system-prompt-section
                      registry ctx
                      (list :name "legacy:section" :order 1 :text "from legacy"))))
               (is (equal '("harness:identity" "deployment:persona-prefix"
                            "legacy:section" "deployment:persona-suffix")
                          (section-names (assembled ctx))))
               (is (string= (joined +identity+ "Native native-model." "from legacy")
                            (render-prompt (assembled ctx))))
               (funcall dispose)))
        (cordis:fiber-dispose fiber)))))

(test natively-mounts-and-releases-the-built-ins
  ;; The source's built-ins were effects on the service's own fiber.  The native
  ;; service keeps their disposers and runs them in reverse, so stopping the
  ;; providing fiber withdraws them and leaves no residue.
  (let* ((ctx (make-context))
         (service (eikonal.harness.native.system-prompt:make-system-prompt
                   :context ctx
                   :configuration (list :include-harness-identity nil))))
    (eikonal.harness.native.service:activate service)
    (is (equal (list +persona-prefix-section+ +persona-suffix-section+)
               (section-names (system-prompt-assemble service ctx))))
    (eikonal.harness.native.service:deactivate service)
    (is (null (section-names (system-prompt-assemble service ctx))))))
