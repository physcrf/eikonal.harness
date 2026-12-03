;;;; lifecycle.lisp --- the service's activation and disposer contract
;;;;
;;;; The native service is a plain DEFINE-SERVICE class; ACTIVATE resets its
;;;; disposer list and DEACTIVATE runs it in reverse, which is what makes a
;;;; partial activation safe to roll back and a reload start clean.

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(test activate-resets-the-disposer-list-and-deactivate-runs-it-in-reverse
  (let ((service (make-llm-runtime))
        (order '()))
    (eikonal.harness.native.service:activate service)
    (eikonal.harness.native.service:service-add-disposers
     service
     (list (lambda () (push :first order))
           (lambda () (push :second order))))
    (eikonal.harness.native.service:deactivate service)
    (is (same (list :first :second) order))
    (is (null (eikonal.harness.native.service:service-disposers service)))))
