;;;; suite.lisp --- the exclusive registration

(in-package #:eikonal.harness.computer-use.computer-use/tests)

(def-suite computer-use-suite :description "The computer-use capability registry.")

(in-suite computer-use-suite)

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test a-provider-takes-the-sole-slot
  (let ((registry (make-computer-use-registry)))
    (is (null (computer-use-provider-name registry)))
    (register-computer-use-provider registry "cua")
    (is (equal "cua" (computer-use-provider-name registry)))))

(test a-second-registration-fails-even-with-the-same-name
  (let ((registry (make-computer-use-registry)))
    (register-computer-use-provider registry "cua")
    (let ((message (handler-case (progn (register-computer-use-provider registry "cua") nil)
                     (error (condition) (princ-to-string condition)))))
      (is (search "already registered" message))
      (is (search "cua" message)))))

(test the-disposer-clears-only-its-own-registration
  (let* ((registry (make-computer-use-registry))
         (dispose (register-computer-use-provider registry "cua")))
    (funcall dispose)
    (is (null (computer-use-provider-name registry)))
    ;; After release another provider may register.
    (register-computer-use-provider registry "native")
    (is (equal "native" (computer-use-provider-name registry)))
    ;; Disposing the released registration again does not take the new one.
    (funcall dispose)
    (is (equal "native" (computer-use-provider-name registry)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'computer-use-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness computer-use registry Common Lisp port~%"
            passed)
    (unless passed
      (error "The computer-use registry test suite failed."))
    passed))
