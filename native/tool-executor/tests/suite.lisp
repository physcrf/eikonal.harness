;;;; suite.lisp --- the native executor service's checks
;;;;
;;;; The composition is the real one: a cordis tool registry and the native
;;;; service mounted through the adapter.  The cases pin selection, refusal of a
;;;; second selection, and restoration on disposal.

(in-package #:eikonal.harness.native.tool-executor/tests)

(def-suite native-executor-suite
  :description "Selecting native execution from a native service.")

(in-suite native-executor-suite)

(defun mounted ()
  "A context with the prompt registry and the tool registry, as the tree mounts them."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (cordis:context-plugin ctx 'eikonal.harness.core.tools:tool-runtime '())
    ctx))

(defun registry-of (ctx)
  (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+))

(defun mount (ctx)
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list (make-native-executor :registry (registry-of ctx)))
         :provide nil)))

(test mounting-selects-native-execution
  (let* ((ctx (mounted))
         (inherited (eikonal.harness.core.tools:tool-runtime-executor (registry-of ctx))))
    (mount ctx)
    (is (typep (eikonal.harness.core.tools:tool-runtime-executor (registry-of ctx))
               'eikonal.harness.core.tools:native-tool-executor))
    (is (not (eq inherited (eikonal.harness.core.tools:tool-runtime-executor
                            (registry-of ctx)))))))

(test a-second-selection-is-refused
  (let ((ctx (mounted)))
    (mount ctx)
    (signals eikonal.harness.core.tools:tool-executor-conflict-error
      (eikonal.harness.core.tools:tool-runtime-set-executor
       (registry-of ctx)
       (eikonal.harness.core.tools:make-native-tool-executor)))))

(test unloading-restores-no-selection
  (let* ((ctx (mounted))
         (fiber (mount ctx))
         (selected (eikonal.harness.core.tools:tool-runtime-executor (registry-of ctx))))
    (is (typep selected 'eikonal.harness.core.tools:native-tool-executor))
    (cordis:fiber-dispose fiber)
    (let ((after (eikonal.harness.core.tools:tool-runtime-executor (registry-of ctx))))
      (is (null after))
      (is (not (eq selected after))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests native-executor-suite "Native tool executor service")
