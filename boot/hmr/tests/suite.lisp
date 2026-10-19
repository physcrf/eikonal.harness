;;;; suite.lisp --- the exclusive transaction

(in-package #:eikonal.harness.boot.hmr/tests)

(def-suite hmr-suite :description "The HMR exclusive transaction.")

(in-suite hmr-suite)

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test a-transaction-runs-and-is-counted
  (let ((hub (make-hmr-hub)))
    (is (eq :done (hmr-run-exclusive hub (lambda () :done))))
    (is (= 1 (eikonal.harness.boot.hmr::hmr-hub-runs hub)))
    (is (not (hmr-disposed-p hub)))))

(test a-nested-transaction-is-refused-rather-than-queued
  (let ((hub (make-hmr-hub))
        (caught nil))
    (hmr-run-exclusive
     hub (lambda ()
           (handler-case (hmr-run-exclusive hub (lambda () :inner))
             (hmr-nested-error () (setf caught t)))))
    (is (not (null caught)))
    ;; The outer transaction still counted once: the refusal cost nothing.
    (is (= 1 (eikonal.harness.boot.hmr::hmr-hub-runs hub)))))

(test a-disposed-hub-refuses-every-transaction
  (let ((hub (make-hmr-hub)))
    (hmr-dispose hub)
    (is (hmr-disposed-p hub))
    (let ((caught nil))
      (handler-case (hmr-run-exclusive hub (lambda () :never))
        (hmr-disposed-error () (setf caught t)))
      (is (not (null caught))))
    (is (zerop (eikonal.harness.boot.hmr::hmr-hub-runs hub)))))

(test a-failed-transaction-does-not-poison-the-next
  (let ((hub (make-hmr-hub)))
    (is (refused-p (lambda () (hmr-run-exclusive hub (lambda () (error "boom"))))))
    ;; The flag was unwound, so the next transaction runs.
    (is (eq :fine (hmr-run-exclusive hub (lambda () :fine))))
    ;; And nesting is still detected afterwards.
    (let ((caught nil))
      (hmr-run-exclusive hub
                         (lambda ()
                           (handler-case (hmr-run-exclusive hub (lambda () :inner))
                             (hmr-nested-error () (setf caught t)))))
      (is (not (null caught))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'hmr-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness HMR transaction Common Lisp port~%"
            passed)
    (unless passed
      (error "The HMR transaction test suite failed."))
    passed))
