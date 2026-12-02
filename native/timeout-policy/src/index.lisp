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

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun %timeout-result (timeout-ms)
  (let ((message (format nil "tool call timed out after ~ams" timeout-ms)))
    (list :content (vector (list :type :text :text (format nil "Error: ~a" message)))
          :is-error t
          :error (list :message message
                       :info (list :name "ToolTimeoutError" :code +tool-timeout+)))))

(define-service timeout-policy
    (:documentation
     "The timeout wrapper: REGISTRY resolves a tool's declared budget, ON registers
the `tools/execute' waterfall listener, and DEACTIVATE withdraws it.")
  ((registry :initarg :registry :reader timeout-policy-registry)
   (on :initarg :on :reader timeout-policy-on)
   (disposers :initform '() :accessor timeout-policy-disposers)))

(defun %wrap (service exec next)
  "Delegate EXEC through NEXT, enforcing its tool's declared budget."
  (let* ((registry (timeout-policy-registry service))
         (definition (tool-runtime-get registry (execution-name exec)
                                       (execution-agent exec)))
         (timeout-ms (and definition (%field definition "timeout-ms"))))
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
  (push (funcall (timeout-policy-on service) 'tools/execute
                 (lambda (exec next) (%wrap service exec next)))
        (timeout-policy-disposers service))
  service)

(defmethod deactivate ((service timeout-policy))
  (dolist (dispose (timeout-policy-disposers service))
    (funcall dispose))
  (setf (timeout-policy-disposers service) '())
  (values))
