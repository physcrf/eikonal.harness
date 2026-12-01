;;;; retry-policy.lisp --- provider retry policy resolution

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +path+ "provider.retryPolicy")

(test resolves-normal-defaults
  (is (same (list :mode :normal
                   :max-retries 5
                   :retryable-codes (vector "EMPTY_RESPONSE" "RATE_LIMIT" "SERVER"
                                            "TIMEOUT" "TRANSPORT")
                   :initial-delay-ms 500
                   :max-delay-ms 10000
                   :jitter-ratio 0.1)
             (resolve-retry-policy nil +path+))))

(test the-empty-response-code-leads-the-default-retryable-set
  ;; A degenerate completion produced nothing durable, so repeating it cannot
  ;; duplicate an effect.
  (is (same +empty-response-code+
             (aref (retry-policy-retryable-codes (resolve-retry-policy nil +path+)) 0))))

(test resolves-and-detaches-a-configured-normal-policy
  (let* ((codes (make-array 1 :adjustable t :fill-pointer 1
                            :initial-contents (list "BUSY")))
         (config (list :mode :normal
                       :max-retries 4
                       :retryable-codes codes
                       :backoff (list :initial-delay-ms 25 :max-delay-ms 100
                                      :jitter-ratio 0)))
         (policy (resolve-retry-policy config +path+)))
    ;; the caller keeps growing its own vector
    (vector-push-extend "LATE" codes)
    (is (same (list :mode :normal
                    :max-retries 4
                    :retryable-codes (vector "BUSY")
                    :initial-delay-ms 25
                    :max-delay-ms 100
                    :jitter-ratio 0)
              policy))))

(test resolves-always-mode-with-the-default-backoff
  (is (same (list :mode :always
                   :initial-delay-ms 500
                   :max-delay-ms 10000
                   :jitter-ratio 0.1)
             (resolve-retry-policy (list :mode :always) +path+)))
  (is (not (null +retry-policy-schema+))))

(test ignores-normal-only-fields-retained-after-switching-to-always
  ;; Layered configuration keeps the fields a previous mode declared; always mode
  ;; ignores them rather than refusing the configuration that holds them.
  (is (same (list :mode :always
                   :initial-delay-ms 500
                   :max-delay-ms 10000
                   :jitter-ratio 0.1)
             (resolve-retry-policy (list :mode :always
                                         :max-retries 5
                                         :retryable-codes (vector "SERVER"))
                                   +path+))))

(test accepts-a-delay-the-original-would-refuse
  ;; The original caps both delays at MAX_TIMER_DELAY_MS because Node's
  ;; setTimeout silently clamps a larger value; nothing here clamps, so the bound
  ;; is gone and this resolves.
  (let ((policy (resolve-retry-policy
                 (list :mode :normal
                       :backoff (list :initial-delay-ms 2147483648
                                      :max-delay-ms 2147483648))
                 +path+)))
    (is (= 2147483648 (retry-policy-initial-delay-ms policy)))
    (is (= 2147483648 (retry-policy-max-delay-ms policy)))))

(test rejects-an-invalid-policy
  (dolist (case
           (list
            (cons (list :mode :normal :max-retries -1) "max-retries")
            (cons (list :mode :normal :max-retries 1.5) "max-retries")
            (cons (list :mode :normal :max-retries 9007199254740992) "max-retries")
            (cons (list :mode :always :backoff (list :initial-delay-ms 0)) "initial-delay-ms")
            (cons (list :mode :normal :backoff
                        (list :max-delay-ms sb-ext:double-float-positive-infinity))
                  "max-delay-ms")
            (cons (list :mode :normal :backoff
                        (list :initial-delay-ms 20 :max-delay-ms 10))
                  "less than or equal")
            (cons (list :mode :always :backoff (list :jitter-ratio 1.1)) "jitter-ratio")
            (cons (list :mode :normal :retryable-codes (vector)) "must not be empty")
            (cons (list :mode :normal :retryable-codes (vector "SERVER" "SERVER")) "duplicates")
            (cons (list :mode :normal :retryable-codes (vector "")) "non-empty strings")
            (cons (list :mode :normal :retryable-codes (vector 429)) "non-empty strings")
            (cons (list :mode :normal :max-retires 1) "unknown key")
            (cons (list :mode :always :backoff (list :initial-delay 1)) "unknown key")
            (cons (list :mode :sometimes) "must be :NORMAL or :ALWAYS")
            (cons (list :provider "p") "must be :NORMAL or :ALWAYS")))
    (let ((text (error-text (lambda () (resolve-retry-policy (car case) +path+)))))
      (is (and text (not (null (search (cdr case) text))))
          (format nil "~s should report ~s, got ~s" (car case) (cdr case) text)))))

(test names-the-path-a-configuration-error-is-under
  (let ((text (error-text (lambda () (resolve-retry-policy
                                      (list :mode :normal
                                            :backoff (list :jitter-ratio 2))
                                      "deepseek.retryPolicy")))))
    (is (search "deepseek.retryPolicy.backoff.jitter-ratio" text))))
