;;;; package.lisp --- package definition

(defpackage #:dsh.llm.llm-retry
  (:use #:cl)
  (:import-from #:dsh.llm.llm
                #:retry-policy-mode
                #:retry-policy-max-retries
                #:retry-policy-retryable-codes
                #:retry-policy-initial-delay-ms
                #:retry-policy-max-delay-ms
                #:retry-policy-jitter-ratio)
  (:export
   ;; the durable records a scheduled retry writes
   #:+retry-event+
   #:+retry-started-event+
   ;; one route policy's identity, and the state entry keyed by it
   #:retry-policy-key
   #:retry-state-key
   ;; the delay one attempt waits
   #:local-delay
   ;; the decision
   #:recover-request-error))
