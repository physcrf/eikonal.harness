(in-package #:eikonal.harness.native.context-provider/tests)

(def-suite context-provider-suite
  :description "The RH1.3 context-provider protocol.")

(in-suite context-provider-suite)

(defun run-tests ()
  (let ((result (run 'context-provider-suite)))
    (explain! result)
    (unless (results-status result)
      (error "context-provider tests failed."))))

(test providers-run-in-priority-order
  (let ((*context-providers* '()))
    (register-context-provider (make-context-provider :low :priority 1 :collect (lambda (ctx) (declare (ignore ctx)) "low")))
    (register-context-provider (make-context-provider :high :priority 10 :collect (lambda (ctx) (declare (ignore ctx)) "high")))
    (is (equal '(:high :low)
               (mapcar #'context-section-name (context-sections nil))))))

(test per-provider-cap-and-total-budget
  (let ((*context-providers* '()))
    (register-context-provider
     (make-context-provider :long :priority 10 :max-tokens 2
                            :collect (lambda (ctx) (declare (ignore ctx))
                                       "0123456789abcdef")))
    (register-context-provider
     (make-context-provider :small :priority 5
                            :collect (lambda (ctx) (declare (ignore ctx)) "abcd")))
    (let ((sections (context-sections nil)))
      (is (= 2 (length sections)))
      (is (= 2 (context-section-tokens (first sections))))
      (is (equal "01234567" (context-section-text (first sections)))))
    ;; Budget 2: the long section (2) fits, the small one (1) does not.
    (is (equal '(:long)
               (mapcar #'context-section-name (context-sections nil :budget 2))))))

(test a-nil-section-is-skipped
  (let ((*context-providers* '()))
    (register-context-provider (make-context-provider :none :collect (lambda (ctx) (declare (ignore ctx)) nil)))
    (is (null (context-sections nil)))))

(test registering-same-name-replaces
  (let ((*context-providers* '()))
    (register-context-provider (make-context-provider :buffer :collect (lambda (ctx) (declare (ignore ctx)) "old")))
    (register-context-provider (make-context-provider :buffer :collect (lambda (ctx) (declare (ignore ctx)) "new")))
    (is (= 1 (length *context-providers*)))
    (is (equal "new" (context-section-text (first (context-sections nil)))))))

(test the-define-macro-registers-at-runtime
  (let ((*context-providers* '()))
    (eval '(define-context-provider :macro-test
             :priority 7
             :collect (lambda (ctx) (declare (ignore ctx)) "macro body")))
    (is (equal '(:macro-test)
               (mapcar #'context-section-name (context-sections nil))))))

(test context-prompt-renders-headings-and-bodies
  (let ((sections (list (make-context-section :buffer "line one")
                        (make-context-section :diagnostics "error at 1:1"))))
    (is (equal (format nil "## buffer~%line one~%~%## diagnostics~%error at 1:1")
               (context-prompt sections)))))

(defun eikonal.harness.api/tests::run-tests ()
  "Run both the API suite and the merged context-provider suite."
  (let ((api (run 'eikonal.harness.api/tests::api-suite))
        (context (run 'context-provider-suite)))
    (explain! api)
    (explain! context)
    (unless (and (results-status api) (results-status context))
      (error "api tests failed."))))

(test a-malformed-context-provider-is-refused-at-expansion
  (fiveam:signals error
    (macroexpand-1 '(eikonal.harness.native.context-provider:define-context-provider "not-a-name"))))
