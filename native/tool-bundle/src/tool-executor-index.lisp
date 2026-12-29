;;;; index.lisp --- selecting native function calling
;;;;
;;;; Ported from EIKONAL.HARNESS.CORE.TOOL-EXECUTOR-NATIVE with the registration
;;;; changed: the registry arrives as a constructor argument, and the disposer
;;;; TOOL-RUNTIME-SET-EXECUTOR answered is what DEACTIVATE calls.

(in-package #:eikonal.harness.native.tool-executor)

(define-service native-executor
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+)
     :documentation
     "Select native function calling for the deployment this service mounts in.

The registry is injected; activating replaces whatever executor the composition
inherited, and deactivating restores the no-selection state the registry had,
because an unloaded service must not leave a different execution form behind.")
  ((registry :initarg :registry :reader native-executor-registry)
   (disposer :initform nil :accessor native-executor-disposer)))

(defmethod activate ((service native-executor))
  (setf (native-executor-disposer service)
        (tool-runtime-set-executor (native-executor-registry service)
                                   (make-native-tool-executor)))
  service)

(defmethod deactivate ((service native-executor))
  (let ((disposer (native-executor-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (native-executor-disposer service) nil))
    (values)))
