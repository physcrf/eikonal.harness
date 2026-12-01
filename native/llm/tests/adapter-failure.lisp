;;;; adapter-failure.lisp --- normalizing a value thrown by an adapter

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defclass hostile-value () ()
  (:documentation "A value whose own printing throws, standing in for a hostile coercion."))

(defmethod print-object ((value hostile-value) stream)
  (declare (ignore value stream))
  (error "coercion failed"))

(define-condition carrying-error (harness.error)
  ((failure :initarg :failure :initform nil :reader carrying-error-failure))
  (:documentation
   "A condition carrying serializable facts, the shape LLM-ERROR has upstream.

The class stands in for the one that lands with the service: it exists here to
exercise the seam NORMALIZE-LLM-FAILURE reads the facts through."))

(defmethod eikonal.harness.native.llm::%carried-failure ((condition carrying-error))
  (carrying-error-failure condition))

(defun carrying (failure)
  "A condition whose own code is RATE_LIMIT and which carries FAILURE."
  (make-condition 'carrying-error
                  :message "provider failed"
                  :code "RATE_LIMIT"
                  :failure failure))

;;; ---------------------------------------------------------------------------
;;; Values that are not conditions
;;; ---------------------------------------------------------------------------

(test contains-a-throw-whose-printing-fails
  (is (same (list :message "LLM adapter failed" :code "UNKNOWN")
             (normalize-llm-failure (make-instance 'hostile-value)))))

(test normalizes-primitive-and-empty-throws
  (is (same (list :message "LLM adapter failed" :code "UNKNOWN")
             (normalize-llm-failure "")))
  ;; NIL is what a JavaScript null and undefined both spell here, and PRIN1
  ;; renders it as its own name.
  (is (same (list :message "NIL" :code "UNKNOWN")
             (normalize-llm-failure nil)))
  (is (same (list :message "42" :code "UNKNOWN")
             (normalize-llm-failure 42))))

;;; ---------------------------------------------------------------------------
;;; Conditions
;;; ---------------------------------------------------------------------------

(test a-condition-reports-its-message-and-its-harness-code
  (is (same (list :message "provider failed" :code "RATE_LIMIT")
             (normalize-llm-failure (make-condition 'harness.error
                                                    :message "provider failed"
                                                    :code "RATE_LIMIT"))))
  ;; Third-party conditions are not this taxonomy, so the code is UNKNOWN even
  ;; though the condition prints something.
  (is (same (list :message "boom" :code "UNKNOWN")
             (normalize-llm-failure (make-condition 'simple-error :format-control "boom")))))

(test trusts-a-carried-failure-whose-code-agrees
  (let ((failure (list :message "provider failed" :code "RATE_LIMIT"
                       :status 429 :provider-retry-after-ms 1000
                       :request-id "req-1" :offload-images 2)))
    (is (same failure (normalize-llm-failure (carrying failure))))))

(test refuses-a-carried-failure-whose-code-disagrees
  (is (same (list :message "provider failed" :code "RATE_LIMIT")
             (normalize-llm-failure (carrying (list :message "x" :code "FOREIGN"))))))

(test refuses-a-malformed-carried-failure-whole
  ;; A half-trusted snapshot beside a live condition is worse than the condition
  ;; alone, so any failed member discards the whole payload.
  (dolist (failure (list nil
                         "not a plist"
                         (vector)
                         (list :message "" :code "RATE_LIMIT")
                         (list :message "m" :code "")
                         (list :message "provider failed" :code "RATE_LIMIT" :request-id "")
                         (list :message "m" :code "c" :status 99)
                         (list :message "m" :code "c" :status 600)
                         (list :message "m" :code "c" :provider-retry-after-ms 0)
                         (list :message "m" :code "c" :provider-retry-after-ms :forever)
                         (list :message "m" :code "c" :offload-images 0)
                         (list :message "m" :code "c" :offload-images 1.5)))
    (is (same (list :message "provider failed" :code "RATE_LIMIT")
               (normalize-llm-failure (carrying failure)))
        (format nil "~s should be refused whole" failure))))

(test a-validated-carried-failure-keeps-only-the-members-it-stated
  (is (same (list :message "provider failed" :code "RATE_LIMIT" :status 429)
             (normalize-llm-failure (carrying (list :message "provider failed"
                                                    :code "RATE_LIMIT"
                                                    :status 429))))))
