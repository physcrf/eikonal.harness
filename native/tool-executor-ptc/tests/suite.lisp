;;;; suite.lisp --- the native PTC executor service and the composition it selects
;;;;
;;;; The source suite mounted the Cordis plugin `ptc-tool-executor'.  Here the
;;;; fixture mounts PTC-TOOL-EXECUTOR-SERVICE through NATIVE-CONTEXT-PLUGIN with
;;;; `:provide nil' — the row's effect is the executor selection, not a published
;;;; service — and resolves the tool registry with HOST-SERVICE, the read a hosted
;;;; rule performs.  The four source cases are kept as behavioral cases (the
;;;; source suite had no plugin-metadata assertion to drop), and two lifecycle
;;;; cases pin what the native service adds: the constructor's overlap cap and
;;;; the deactivate path that runs the selection's disposer.

(in-package #:eikonal.harness.native.tool-executor-ptc/tests)

(def-suite ptc-executor-suite
  :description "Selecting PTC execution by mounting a native service.")

(in-suite ptc-executor-suite)

(defun registry-of (ctx)
  "The tool registry CTX provides, read the way a hosted rule reads it."
  (eikonal.harness.native.compat:host-service ctx +tool-runtime-service-name+))

;;; The mounted provider is the seam's concrete stub, because the native base class
;;; is abstract and a plain native service rather than a mountable Cordis plugin.
;;; The transport schema the executor advertises reads the two descriptors, so the
;;; fixture supplies what a real backend would.

(defclass stub-runtime (ptc-runtime) ()
  (:documentation "A concrete PTC runtime the executor can present a transport over."))

(defmethod ptc-runtime-language ((runtime stub-runtime))
  (declare (ignore runtime))
  "typescript")

(defmethod ptc-runtime-isolation ((runtime stub-runtime))
  (declare (ignore runtime))
  "worker-thread")

(defun mounted ()
  "A fresh context with the prompt registry, the tool registry, and the PTC runtime."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.ptc-runtime-testkit:mount-native-ptc-runtime
     ctx (make-instance 'stub-runtime))
    ctx))

(defun mount (ctx &key max-parallel-sub-calls)
  "Mount the native PTC executor service through the compat bridge.

The service is constructed from the instances the mount resolves, and the bridge
provides nothing back to the tree (`:provide nil').  Answers the plugin's fiber,
whose disposal stops the service and runs the selection's disposer."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-ptc-tool-executor-service
                :registry (registry-of ctx)
                :max-parallel-sub-calls max-parallel-sub-calls))
         :provide nil)))

(test mounting-the-row-selects-ptc-execution
  (let ((ctx (mounted)))
    (is (null (tool-runtime-executor (registry-of ctx))))
    (mount ctx)
    (let ((executor (tool-runtime-executor (registry-of ctx))))
      (is (typep executor 'ptc-executor))
      (is (eq :ptc (tool-executor-mode executor))))))

(test the-executor-declares-only-the-transport
  (let ((ctx (mounted)))
    (mount ctx)
    (let ((described (tool-executor-describe (tool-runtime-executor (registry-of ctx)) '())))
      (is (equal (list +run-code-name+) (getf described :known-names)))
      (is (= 1 (length (getf described :schemas))))
      (is (equal +run-code-name+
                 (getf (aref (getf described :schemas) 0) :name))))))

(test selecting-ptc-exposes-the-transport-to-the-registry
  (let ((ctx (mounted)))
    (mount ctx)
    ;; The registry appends the reserved transport to the visible surface only
    ;; under PTC; the executor's selection is what puts the mode there.
    (is (not (null (tool-runtime-get (registry-of ctx) +run-code-name+))))))

(test a-second-executor-row-is-refused
  (let ((ctx (mounted)))
    (mount ctx)
    (handler-case
        (progn (tool-runtime-set-executor (registry-of ctx)
                                          (eikonal.harness.native.tools:make-native-tool-executor))
               (fail "a second selection should have signalled"))
      (tool-executor-conflict-error () (pass "second selection refused")))))

(test the-row-applies-its-overlap-cap
  ;; The cap is the row's constructor argument, and the source applied it before
  ;; selecting the executor.  A mount that states none leaves the registry's own
  ;; value alone.
  (let* ((ctx (mounted))
         (registry (registry-of ctx)))
    (is (= 10 (tool-runtime-max-parallel-sub-calls registry)))
    (mount ctx :max-parallel-sub-calls 3)
    (is (= 3 (tool-runtime-max-parallel-sub-calls registry)))))

(test unloading-restores-no-selection
  (let* ((ctx (mounted))
         (fiber (mount ctx))
         (selected (tool-runtime-executor (registry-of ctx))))
    (is (typep selected 'ptc-executor))
    (cordis:fiber-dispose fiber)
    ;; Disposing the row runs the selection's disposer, so nothing keeps running
    ;; a dead row; a fresh selection is the composition's next decision.
    (let ((after (tool-runtime-executor (registry-of ctx))))
      (is (null after))
      (is (not (eq selected after))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests ptc-executor-suite "Harness native PTC tool executor port")
