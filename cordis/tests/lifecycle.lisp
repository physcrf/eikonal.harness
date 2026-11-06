;;;; lifecycle.lisp --- plugin scope release semantics

(in-package #:cordis/tests)

(in-suite cordis-suite)

(test plugin-scope-runs-disposers-newest-first-and-once
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (order '()))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :first)))))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :second)))))
    (plugin-scope-dispose scope)
    (is (equal '(:second :first) order))
    (plugin-scope-dispose scope)
    (is (equal '(:second :first) order))))

(test with-plugin-scope-disposes-even-when-the-body-signals
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (disposed 0))
    (handler-case
        (with-plugin-scope (scope)
          (plugin-scope-add-disposer scope (lambda () (incf disposed)))
          (error "boom"))
      (error () nil))
    (is (= 1 disposed))))
