;;;; index.lisp --- the cooperative tool-call timeout enforcer
;;;;
;;;; Ported from EIKONAL.HARNESS.GUARD.TIMEOUT-POLICY with the registration
;;;; changed: the wrapper is a native service whose REGISTRY and listener
;;;; capability arrive as constructor arguments, so the system uses no container
;;;; symbol.  The enforcement itself is unchanged, including the cooperative
;;;; contract: the timer notifies, the body is expected to reach quiescence on its
;;;; own, and only a deadline that fired first replaces the result.

(in-package #:eikonal.harness.native.timeout-policy)

(alexandria:define-constant +tool-timeout+ "TOOL_TIMEOUT"
  :test #'equalp
  :documentation "The code owned by this policy, used to classify its own deadline
and to label the replacement result.")

(defparameter +default-dispatch-timeout-ms+ +default-tool-timeout-ms+
  "Default budget for a tool that does not declare `timeout-ms' (10 minutes).

B3：每次 dispatch 都要有预算，不能因为工具没声明就无限等。工具自己的
`timeout-ms' 优先；需要更长的工具显式声明更大值。NIL 关闭默认预算（只用于测试
或嵌入方自行管理 deadline 的场景）。")

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun %timeout-result (timeout-ms)
  (let ((message (format nil "tool call timed out after ~ams" timeout-ms)))
    (list :content (vector (list :type :text :text (format nil "Error: ~a" message)))
          :is-error t
          :error (list :message message
                       :info (list :name "ToolTimeoutError" :code +tool-timeout+)))))

(define-service timeout-policy
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The timeout wrapper: REGISTRY resolves a tool's declared budget, ON registers
the `tools/execute' waterfall listener, and DEACTIVATE withdraws it.

B3：没有声明 `timeout-ms' 的工具用 DEFAULT-TIMEOUT-MS（默认 10 分钟），所以每次
dispatch 都有预算；DEFAULT-TIMEOUT-MS 为 NIL 时才退回「不设 deadline」的旧行为。")
  ((registry :initarg :registry :reader timeout-policy-registry)
   (on :initarg :on :reader timeout-policy-on)
   (default-timeout-ms :initarg :default-timeout-ms
                       :initform +default-dispatch-timeout-ms+
                       :reader timeout-policy-default-timeout-ms)))

(defun %wrap (service exec next)
  "Delegate EXEC through NEXT, enforcing its tool's declared budget."
  (let* ((registry (timeout-policy-registry service))
         (definition (tool-runtime-get registry (execution-name exec)
                                       (execution-agent exec)))
         (declared (and definition (%field definition "timeout-ms")))
         (timeout-ms (or declared
                         (timeout-policy-default-timeout-ms service))))
    (if (null timeout-ms)
        (funcall next)
        (let* ((upstream (execution-signal exec))
               (deadline (make-deadline upstream (/ timeout-ms 1000) +tool-timeout+)))
          (setf (execution-signal exec) (deadline-signal deadline))
          (unwind-protect
               (let ((result (funcall next)))
                 ;; A nested outer deadline reads as an ordinary cancel here: the
                 ;; classification is scoped by this policy's own code.
                 (if (timeout-of (deadline-signal deadline) +tool-timeout+)
                     (%timeout-result timeout-ms)
                     result))
            (setf (execution-signal exec) upstream)
            (deadline-dispose deadline))))))

(defmethod activate ((service timeout-policy))
  (service-add-disposer
   service
   (funcall (timeout-policy-on service) 'tools/execute
            (lambda (exec next) (%wrap service exec next))))
  service)
