;;;; suite.lisp --- the native policy's checks
;;;;
;;;; The composition is the real one: a cordis tool registry and the native policy
;;;; mounted beside it through the adapter.  The cases pin the four properties the
;;;; ported suite exists for: no budget means no wrapper, a fast budget keeps the
;;;; tool's own result, a cooperative overrun becomes TOOL_TIMEOUT, and disposal
;;;; withdraws the wrapper.

(in-package #:eikonal.harness.native.timeout-policy/tests)

(def-suite timeout-suite
  :description "Native timeout policy: delegation, replacement, withdrawal.")

(in-suite timeout-suite)

(defun mounted ()
  "A context with the prompt registry, the tool registry, and the native policy."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (let ((registry (cordis:context-get
                     ctx eikonal.harness.native.tools:+tool-runtime-service-name+))
          (policy (make-timeout-policy
                   :registry (cordis:context-get
                              ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
                   :on (eikonal.harness.native.compat:listener-capability ctx))))
      (cordis:context-plugin ctx 'eikonal.harness.native.compat:native-context-plugin
                             (list :services (list policy) :provide nil))
      (values ctx registry))))

(defun register (ctx definition)
  (eikonal.harness.native.tools:tool-runtime-register
   (cordis:context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
   ctx definition))

(defun call (ctx name &key signal)
  (eikonal.harness.native.tools:tool-runtime-execute
   (cordis:context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
   (list :call-id "c1" :name name :arguments +empty-object+
         :signal (or signal (make-abort-signal)))))

(defun text-of (result)
  (getf (first (coerce (getf result :content) 'list)) :text))

(defun error-info-of (result)
  (getf (getf result :error) :info))

(defun wait-for-abort (signal &optional (limit 2.0))
  (let ((until (+ (get-internal-real-time)
                  (round (* limit internal-time-units-per-second)))))
    (loop while (and (not (abort-signal-aborted-p signal))
                     (<= (get-internal-real-time) until))
          do (sleep 0.005))
    (abort-signal-aborted-p signal)))

(defun a-tool (name &key timeout-ms capture body)
  (eikonal.harness.native.tools:define-tool
   (list :name name
         :description "test tool"
         :parameters +empty-object+
         :timeout-ms timeout-ms
         :output (list :schema (list "type" "string")
                       :render (lambda (args value)
                                 (declare (ignore args))
                                 (vector (list :type :text :text value))))
         :execute (lambda (args exec)
                    (declare (ignore args))
                    (when capture (funcall capture (eikonal.harness.native.tools:execution-signal exec)))
                    (funcall (or body (lambda () "ok")))))))

;;; ---------------------------------------------------------------------------

(test an-unbudgeted-tool-delegates-unchanged
  (multiple-value-bind (ctx) (mounted)
    (let ((upstream (make-abort-signal))
          (seen nil))
      (register ctx (a-tool "probe" :capture (lambda (signal) (setf seen signal))))
      (let ((result (call ctx "probe" :signal upstream)))
        (is (not (getf result :is-error)))
        (is (equal "ok" (text-of result)))
        (is (eq upstream seen))))))

(test a-fast-budgeted-tool-keeps-its-own-result
  (multiple-value-bind (ctx) (mounted)
    (register ctx (a-tool "fast" :timeout-ms 10000))
    (is (equal "ok" (text-of (call ctx "fast"))))))

(test a-cooperative-overrun-becomes-tool-timeout-through-the-registry
  (multiple-value-bind (ctx) (mounted)
    (register ctx
              (eikonal.harness.native.tools:define-tool
               (list :name "slow"
                     :description "stops when aborted"
                     :parameters +empty-object+
                     :timeout-ms 100
                     :output (list :schema (list "type" "string")
                                   :render (lambda (args value)
                                             (declare (ignore args))
                                             (vector (list :type :text :text value))))
                     :execute (lambda (args exec)
                                (declare (ignore args))
                                (wait-for-abort
                                 (eikonal.harness.native.tools:execution-signal exec))
                                "stopped cooperatively"))))
    (let* ((result (call ctx "slow"))
           (info (error-info-of result)))
      (is (eq t (getf result :is-error)))
      (is (equal "TOOL_TIMEOUT" (getf info :code)))
      (is (search "timed out after 100ms" (getf (getf result :error) :message))))))

(test disposal-withdraws-the-wrapper
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (let* ((registry (cordis:context-get
                      ctx eikonal.harness.native.tools:+tool-runtime-service-name+))
           (policy (make-timeout-policy
                    :registry registry
                    :on (eikonal.harness.native.compat:listener-capability ctx)))
           (fiber (cordis:context-plugin
                   ctx 'eikonal.harness.native.compat:native-context-plugin
                   (list :services (list policy) :provide nil))))
      (cordis:fiber-dispose fiber)
      ;; With the policy gone the cooperative body is not wrapped; it returns the
      ;; signal it was handed, un-aborted, rather than a TOOL_TIMEOUT result.
      (register ctx
                (eikonal.harness.native.tools:define-tool
                 (list :name "slow"
                       :description "stops when aborted"
                       :parameters +empty-object+
                       :timeout-ms 50
                       :output (list :schema (list "type" "string")
                                     :render (lambda (args value)
                                               (declare (ignore args))
                                               (vector (list :type :text :text value))))
                       :execute (lambda (args exec)
                                  (declare (ignore args))
                                  (if (wait-for-abort
                                       (eikonal.harness.native.tools:execution-signal exec)
                                       0.3)
                                      "aborted"
                                      "not-aborted")))))
      (let ((result (call ctx "slow")))
        (is (not (eq t (getf result :is-error))))
        (is (equal "not-aborted" (text-of result)))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests timeout-suite "Native timeout policy")
