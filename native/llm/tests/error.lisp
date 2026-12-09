;;;; error.lisp --- the harness error base and the provider-message classifiers

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defun harness (message code &optional cause)
  (make-condition 'harness.error :message message :code code :cause cause))

;;; ---------------------------------------------------------------------------
;;; The condition
;;; ---------------------------------------------------------------------------

(test a-harness-error-carries-a-code-beside-its-message
  (let ((condition (harness "provider failed" "RATE_LIMIT")))
    (is (same "provider failed" (harness.error.message condition)))
    (is (same "RATE_LIMIT" (harness.error.code condition)))
    (is (null (harness.error.cause condition)))
    (is (same "provider failed" (princ-to-string condition)))))

(test narrows-only-a-harness-error
  (is (is-harness-error (harness "x" "X")))
  (is (not (is-harness-error (make-condition 'simple-error :format-control "x"))))
  (is (not (is-harness-error nil)))
  (is (not (is-harness-error 42))))

(test publishes-the-canonical-codes
  (is (same "CONTEXT_WINDOW_EXCEEDED" +context-window-exceeded-code+))
  (is (same "QUOTA" +quota-exceeded-code+))
  (is (same "EMPTY_RESPONSE" +empty-response-code+))
  (is (same "INVALID_CREDENTIAL" +invalid-credential-code+))
  (is (same "IMAGE_OFFLOAD_REQUIRED" +image-offload-required-code+)))

;;; ---------------------------------------------------------------------------
;;; Reading provider wording
;;; ---------------------------------------------------------------------------

(test recognizes-context-overflow-wording
  (dolist (detail (list "context_length_exceeded"
                        "This model's maximum context length is 128000 tokens"
                        "the request is too large for this model's context window"
                        "prompt exceeds the model context length"
                        "input is too long for this model"
                        "context-window-exceeded"))
    (is (is-context-window-exceeded-error detail) detail))
  (dolist (detail (list "rate limit exceeded" "invalid api key" "" "context deadline"))
    (is (not (is-context-window-exceeded-error detail)) detail)))

(test recognizes-terminal-quota-wording
  (dolist (detail (list "insufficient_quota"
                        "insufficient balance"
                        "Insufficient credits"
                        "quota exceeded"
                        "usage limit reached"
                        "you exceeded your current quota"
                        "balance exhausted"
                        "credit depleted"
                        "out of credits"
                        "out of budget"))
    (is (is-quota-exceeded-error detail) detail))
  ;; A transient rate limit is a different failure with a different remedy.
  (dolist (detail (list "rate limit exceeded" "too many requests" ""))
    (is (not (is-quota-exceeded-error detail)) detail)))

;;; ---------------------------------------------------------------------------
;;; Rendering a chain
;;; ---------------------------------------------------------------------------

(test renders-a-cause-chain-outermost-first
  (let* ((inner (harness "inner failed" "RATE_LIMIT"))
         (outer (harness "outer failed" "SERVER" inner)))
    (is (same "outer failed: inner failed" (error-chain outer)))
    (is (same "inner failed" (error-chain inner)))))

(test skips-a-cause-that-repeats-the-message
  ;; A wrapper built as `(error 'harness.error :message (princ-to-string value)
  ;; :cause value)` would otherwise render the same text twice.
  (let ((wrapper (harness "boom" "UNKNOWN" (harness "boom" "UNKNOWN"))))
    (is (same "boom" (error-chain wrapper)))))

(test marks-a-cycle-where-it-returns
  (let* ((first (harness "a" "X"))
         (second (harness "b" "X" first)))
    (setf (slot-value first 'eikonal.harness.native.llm::cause) second)
    (is (same "a: b: <circular cause>" (error-chain first)))))

(test renders-a-shared-cause-in-full-both-times
  ;; A diamond is not a cycle: the path holds only the active ancestors.
  (let* ((shared (harness "shared" "X"))
         (left (harness "a" "X" shared))
         (right (harness "b" "X" shared)))
    (is (same "outer: a: shared" (error-chain (harness "outer" "X" left))))
    (is (same "b: shared" (error-chain right)))))

(test renders-a-value-that-is-not-a-condition
  (is (same "42" (error-chain 42)))
  ;; a plain plist naming a message renders that message
  (is (same "boom" (error-chain (list :message "boom" :code "X"))))
  (is (same "plain" (error-chain "plain"))))

(test collapses-a-node-whose-own-printing-throws
  ;; The guard sits at every level, so the hostile node collapses while its
  ;; ancestors still render.
  (let ((hostile (make-instance 'hostile-value)))
    (is (same "<unrenderable value>" (error-chain hostile)))
    (is (same "wrapper: <unrenderable value>" (error-chain (harness "wrapper" "X" hostile))))))

;;; ---------------------------------------------------------------------------
;;; DEFINE-HARNESS-ERROR
;;; ---------------------------------------------------------------------------

(define-harness-error test-refusal-error (harness.error)
    (:code "TEST_REFUSAL"
     :documentation "A test-only refusal used to exercise the macro."))

(define-harness-error test-family-error (harness.error)
    (:abstract t
     :documentation "A test-only family base."))

(defun registration-of (name)
  "NAME's entry in the load-time registry, or NIL."
  (find name (harness-error-registrations)
        :key #'harness-error-registration-name))

(test a-defined-error-registers-a-code
  (let ((entry (registration-of 'test-refusal-error)))
    (is (not (null entry)))
    (is (same "TEST_REFUSAL" (harness-error-registration-code entry)))
    (is (null (harness-error-registration-abstract entry)))
    (is (subtypep 'test-refusal-error 'harness.error))))

(test a-defined-error-reports-its-message-or-code
  (is (same "boom" (princ-to-string (make-condition 'test-refusal-error :message "boom"))))
  (is (same "TEST_REFUSAL" (princ-to-string (make-condition 'test-refusal-error)))))

(test an-abstract-error-registers-without-a-code
  (let ((entry (registration-of 'test-family-error)))
    (is (not (null entry)))
    (is (null (harness-error-registration-code entry)))
    (is (eq t (harness-error-registration-abstract entry)))
    (is (subtypep 'test-family-error 'harness.error))))

(test a-harness-error-without-a-code-is-an-expansion-error
  (signals error
    (macroexpand-1 '(define-harness-error ghost-harness-error (error) ())))
  (signals error
    (macroexpand-1 '(define-harness-error ghost-harness-error (error)
                       (:abstract t :code "X")
                     ()))))
