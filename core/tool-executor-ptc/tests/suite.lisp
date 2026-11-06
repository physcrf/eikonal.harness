;;;; suite.lisp --- the PTC executor plugin and the composition it selects

(in-package #:eikonal.harness.core.tool-executor-ptc/tests)

(def-suite ptc-executor-suite
  :description "Selecting PTC execution by mounting a row.")

(in-suite ptc-executor-suite)

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-language
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (declare (ignore runtime))
  "typescript")

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-isolation
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (declare (ignore runtime))
  "worker-thread")

(defun mounted ()
  "A fresh context with the prompt registry and the tool registry mounted."
  (let ((ctx (make-context)))
    (context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (context-plugin ctx 'eikonal.harness.core.tools:tool-runtime)
    (context-plugin ctx 'eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime)
    ctx))

(test mounting-the-row-selects-ptc-execution
  (let ((ctx (mounted)))
    (is (null (tool-runtime-executor (registry-of ctx))))
    (context-plugin ctx 'ptc-tool-executor)
    (let ((executor (tool-runtime-executor (registry-of ctx))))
      (is (typep executor 'ptc-executor))
      (is (eq :ptc (tool-executor-mode executor))))))

(test the-executor-declares-only-the-transport
  (let ((ctx (mounted)))
    (context-plugin ctx 'ptc-tool-executor)
    (let ((described (tool-executor-describe (tool-runtime-executor (registry-of ctx)) '())))
      (is (equal (list +run-code-name+) (getf described :known-names)))
      (is (= 1 (length (getf described :schemas))))
      (is (equal +run-code-name+
                 (getf (aref (getf described :schemas) 0) :name))))))

(test selecting-ptc-exposes-the-transport-to-the-registry
  (let ((ctx (mounted)))
    (context-plugin ctx 'ptc-tool-executor)
    ;; The registry appends the reserved transport to the visible surface only
    ;; under PTC; the executor's selection is what puts the mode there.
    (is (not (null (tool-runtime-get (registry-of ctx) +run-code-name+))))))

(test a-second-executor-row-is-refused
  (let ((ctx (mounted)))
    (context-plugin ctx 'ptc-tool-executor)
    (handler-case
        (progn (tool-runtime-set-executor (registry-of ctx)
                                          (eikonal.harness.core.tools:make-native-tool-executor))
               (fail "a second selection should have signalled"))
      (tool-executor-conflict-error () (pass "second selection refused")))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests ptc-executor-suite "Harness PTC tool executor port")
