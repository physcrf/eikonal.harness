;;;; install-registry.lisp --- the install requests one manager owns

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(defun new-control (&key (phase :checking) (aborted nil))
  "A control record whose abort callback records that it ran."
  (list :request-id "request-1"
        :phase phase
        :abort (lambda () (setf (getf aborted :aborted) t))
        :result nil))

(test an-unknown-request-has-no-result-and-is-not-running
  (let ((registry (make-install-registry)))
    (is (null (wait-for-install registry "missing")))
    (is (eq :not-running (getf (cancel-install registry "missing") :status)))))

(test a-registered-request-answers-its-result
  (let ((registry (make-install-registry))
        (control (new-control)))
    (register-install registry "request-1" control)
    (is (null (wait-for-install registry "request-1")))
    (setf (getf control :result) (list :enabled "bundle"))
    (is (equal "bundle" (getf (wait-for-install registry "request-1") :enabled)))))

(test cancelling-before-applying-asks-the-installation-to-stop
  (let* ((registry (make-install-registry))
         (aborted (list :aborted nil))
         (control (list :request-id "request-1" :phase :checking
                        :abort (lambda () (setf (getf aborted :aborted) t)))))
    (register-install registry "request-1" control)
    (is (eq :cancelled (getf (cancel-install registry "request-1") :status)))
    (is (getf aborted :aborted))
    ;; The request stays registered until it settles.
    (is (install-control-for registry "request-1"))))

(test cancelling-while-applying-is-too-late
  (let* ((registry (make-install-registry))
         (aborted (list :aborted nil))
         (control (list :request-id "request-1" :phase :applying
                        :abort (lambda () (setf (getf aborted :aborted) t)))))
    (register-install registry "request-1" control)
    (is (eq :too-late (getf (cancel-install registry "request-1") :status)))
    ;; Nothing was aborted: the bundle is being applied.
    (is (null (getf aborted :aborted)))))

(test phases-move-forward-only-in-the-defined-set
  (let ((control (new-control :phase :checking)))
    (set-install-phase control :installing)
    (is (eq :installing (install-control-phase control)))
    ;; An unknown phase is a programming error, not a silent no-op.
    (let ((caught nil))
      (handler-case (set-install-phase control :publishing)
        (error () (setf caught t)))
      (is (not (null caught))))))

(test a-completed-result-is-not-retained
  (let ((registry (make-install-registry)))
    (register-install registry "request-1" (new-control))
    (is (equal "bundle" (getf (record-install-result registry "request-1" (list :enabled "bundle"))
                               :enabled)))
    ;; The request is gone, so the same id now answers nothing.
    (is (null (wait-for-install registry "request-1")))
    (is (eq :not-running (getf (cancel-install registry "request-1") :status)))))
