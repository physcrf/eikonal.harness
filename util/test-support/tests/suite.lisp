;;;; suite.lisp --- the helpers themselves

(in-package #:eikonal.harness.util.test-support/tests)

(def-suite support-suite :description "The shared test helpers.")

(in-suite support-suite)

(define-condition code-error (error)
  ((code :initarg :code :reader code-error-code)))

(test a-caught-condition-is-returned
  (is (typep (condition-of (lambda () (error "boom"))) 'simple-error))
  ;; A call that returns normally answers NIL, so an assertion can require it.
  (is (null (condition-of (lambda () 42)))))

(test a-refusal-reports-its-text
  (is (search "boom" (refusal-of (lambda () (error "boom")))))
  (is (null (refusal-of (lambda () 42))))
  ;; The text is the report, so a typed condition's own report is what comes back.
  (is (equal "typed refusal" (refusal-of (lambda () (error 'simple-error :format-control "typed refusal"))))))

(test a-code-is-read-through-its-own-accessor
  (let ((condition (make-condition 'simple-error :format-control "x")))
    (declare (ignore condition)))
  (is (null (code-of (lambda () 42) #'identity)))
  ;; A signalled condition's reader is applied to it.
  (is (equal "the-code"
             (code-of (lambda () (error 'code-error :code "the-code"))
                      #'code-error-code))))

(test a-malformed-test-runner-is-refused-at-expansion
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.test-support::define-test-runner
          "not-a-name" probe-suite "label"))))

(eikonal.harness.util.test-support:define-test-runner run-tests support-suite "Harness test support Common Lisp port")
