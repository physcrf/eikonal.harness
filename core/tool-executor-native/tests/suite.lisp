;;;; suite.lisp --- the native executor plugin and the composition it selects

(in-package #:eikonal.harness.core.tool-executor-native/tests)

(def-suite native-executor-suite
  :description "Selecting native execution by mounting a row.")

(in-suite native-executor-suite)

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

(defun mounted ()
  "A fresh context with the prompt registry and the tool registry mounted.

The prompt registry comes first because the tool registry injects it."
  (let ((ctx (make-context)))
    (context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (context-plugin ctx 'eikonal.harness.core.tools:tool-runtime)
    ctx))

(test mounting-the-row-selects-native-execution
  (let* ((ctx (mounted))
         (executor (tool-runtime-executor (registry-of ctx))))
    (context-plugin ctx 'native-tool-executor)
    (is (typep (tool-runtime-executor (registry-of ctx))
              'eikonal.harness.core.tools:native-tool-executor))
    ;; The plugin replaced the inherited default rather than stacking on it.
    (is (not (eq executor (tool-runtime-executor (registry-of ctx)))))))

(test a-second-executor-row-is-refused
  (let ((ctx (mounted)))
    (context-plugin ctx 'native-tool-executor)
    (handler-case
        (progn (tool-runtime-set-executor (registry-of ctx)
                                          (eikonal.harness.core.tools:make-native-tool-executor))
               (fail "a second selection should have signalled"))
      (tool-executor-conflict-error () (pass "second selection refused")))))

(test unloading-the-row-restores-the-built-in-default
  (let* ((ctx (mounted))
         (fiber (context-plugin ctx 'native-tool-executor))
         (selected (tool-runtime-executor (registry-of ctx))))
    (is (typep selected 'eikonal.harness.core.tools:native-tool-executor))
    (fiber-dispose fiber)
    ;; The disposer SET-EXECUTOR answered is what the plugin returned, so the
    ;; registry goes back to its own default instead of staying on a dead row.
    (let ((after (tool-runtime-executor (registry-of ctx))))
      (is (typep after 'eikonal.harness.core.tools:native-tool-executor))
      (is (not (eq selected after))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests native-executor-suite "Harness native tool executor port")
