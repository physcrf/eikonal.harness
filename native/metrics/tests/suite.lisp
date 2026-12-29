;;;; suite.lisp --- derived session metrics and the pluggable sink

(in-package #:eikonal.harness.native.metrics/tests)

(def-suite metrics-suite
  :description "The derived session metrics: tool latency, tokens, tiers, retries.")

(in-suite metrics-suite)

(define-test-runner run-tests metrics-suite "Native session metrics")

;;; ---------------------------------------------------------------------------
;;; Wire events
;;; ---------------------------------------------------------------------------
;;; The collector is fed the same wire plists a session listener receives, so
;;; these helpers build the shapes the durable log actually holds.

(defun wire (type seq time data &key surface-op)
  "One wire event of TYPE at SEQ/TIME over DATA."
  (append (list :type type :seq seq :time time)
          (when surface-op (list :surface-op surface-op))
          (list :data data)))

(defun text-block (text)
  (list :type :text :text text))

(defun tool-call (seq time call-id name)
  (wire :tool/call seq time
        (list :turn 1 :step 1 :call-id call-id :name name :arguments "{}")))

(defun tool-result (seq time call-id &key error)
  (wire :tool/result seq time
        (list :turn 1 :step 1
              :message (eikonal.harness.native.llm:encode-message
                        (eikonal.harness.native.llm:create-tool-result-message
                         call-id (vector (text-block "ok")) (and error t)))
              :error (when error (list :code "E_TOOL" :name "ToolError")))
        :surface-op :append))

(defun assistant-message (seq time &key usage)
  (wire :assistant/message seq time
        (append (list :turn 1 :step 1 :stream (vector)
                      :message (eikonal.harness.native.llm:encode-message
                                (eikonal.harness.native.llm:create-assistant-message
                                 (vector (text-block "hi"))
                                 "deepseek-official" "deepseek-flash")))
                (when usage (list :usage usage)))
        :surface-op :append))

(defun collect-records (events &optional (session-id "s1"))
  (let* ((records '())
         (collector (make-session-metrics
                     :sink (lambda (record) (push record records)))))
    (dolist (event events)
      (session-metrics-observe collector session-id event))
    (nreverse records)))

;;; ---------------------------------------------------------------------------
;;; Records
;;; ---------------------------------------------------------------------------

(test tool-records-derive-duration-and-failure-category
  (let ((records (collect-records
                  (list (tool-call 1 1000 "c1" "read")
                        (tool-call 2 1000 "c2" "write")
                        (tool-result 3 1042 "c1")
                        (tool-result 4 1100 "c2" :error t)))))
    (is (= 2 (length records)))
    (let ((ok (first records)))
      (is (eq :tool (getf ok :kind)))
      (is (string= "read" (getf ok :tool)))
      (is (= 42 (getf ok :duration-ms)))
      (is (not (getf ok :error)))
      (is (null (getf ok :failure-code))))
    (let ((failed (second records)))
      (is (string= "write" (getf failed :tool)))
      (is (= 100 (getf failed :duration-ms)))
      (is (eq t (getf failed :error)))
      (is (string= "E_TOOL" (getf failed :failure-code)))
      (is (string= "ToolError" (getf failed :failure-name))))))

(test tool-records-carry-the-measured-body-duration
  (let ((record (first (collect-records
                        (list (tool-call 1 1000 "c1" "read")
                              (wire :tool/timing 2 1050
                                    (list :turn 1 :step 1
                                          :call-id "c1" :name "read"
                                          :duration-ms 37))
                              (tool-result 3 1100 "c1"))))))
    ;; The durable row difference is still reported, beside the measured body.
    (is (= 100 (getf record :duration-ms)))
    (is (= 37 (getf record :body-duration-ms)))))

(test token-records-carry-usage-and-model
  (let ((token (find :tokens
                     (collect-records
                      (list (assistant-message
                             1 120
                             :usage (list :input-tokens 10 :output-tokens 5
                                          :cache-read-tokens 3
                                          :cache-write-tokens 2))))
                     :key (lambda (record) (getf record :kind)))))
    (is (not (null token)))
    (is (= 20 (getf token :total-tokens)))
    (is (= 10 (getf token :input-tokens)))
    (is (= 5 (getf token :output-tokens)))
    (is (string= "deepseek-official" (getf token :provider)))
    (is (string= "deepseek-flash" (getf token :model)))))

(test turn-records-carry-duration-and-reason-kind
  (let ((turn (find :turn
                    (collect-records
                     (list (wire :turn/start 1 100 (list :turn 1))
                           (wire :turn/end 2 250
                                 (list :turn 1 :reason (list :kind :completed)))))
                    :key (lambda (record) (getf record :kind)))))
    (is (not (null turn)))
    (is (= 150 (getf turn :duration-ms)))
    (is (eq :completed (getf turn :reason-kind)))))

(test version-records-label-prompt-tools-and-model-and-reach-tokens
  (let ((records
          (collect-records
           (list (wire :request/versions 1 100
                       (list :prompt-version "ppp" :tools-version "ttt"
                             :model-version "deepseek-official/deepseek-flash"))
                 (assistant-message
                  2 120 :usage (list :input-tokens 1 :output-tokens 1))))))
    (let ((versions (find :versions records
                          :key (lambda (record) (getf record :kind)))))
      (is (not (null versions)))
      (is (string= "ppp" (getf versions :prompt-version)))
      (is (string= "ttt" (getf versions :tools-version)))
      (is (string= "deepseek-official/deepseek-flash"
                   (getf versions :model-version))))
    (let ((tokens (find :tokens records
                        :key (lambda (record) (getf record :kind)))))
      (is (string= "ppp" (getf tokens :prompt-version)))
      (is (string= "ttt" (getf tokens :tools-version))))))

(test retry-records-carry-provider-budget-and-failure
  (let ((record (first
                 (collect-records
                  (list (wire :llm/retry 1 100
                              (list :turn 1 :step 1
                                    :provider "deepseek-official"
                                    :mode :normal :retry 1 :max-retries 2
                                    :delay-ms 100
                                    :failure (list :code "RATE_LIMITED"
                                                   :name "RateLimitError"))))))))
    (is (eq :retry (getf record :kind)))
    (is (string= "deepseek-official" (getf record :provider)))
    (is (= 1 (getf record :retry)))
    (is (= 2 (getf record :max-retries)))
    (is (string= "RATE_LIMITED" (getf record :failure-code)))))

(test a-non-callable-metrics-sink-is-refused
  (signals type-error (make-session-metrics :sink 42)))

;;; ---------------------------------------------------------------------------
;;; The live feed
;;; ---------------------------------------------------------------------------

(test attach-session-metrics-folds-session-events-and-disposes
  (let* ((host (eikonal.harness.native.host:make-host-context :name "metrics-test"))
         (records '())
         (session (eikonal.harness.native.session:session-create "metrics-live")))
    (unwind-protect
         (progn
           (attach-session-metrics host
                                   (lambda (record) (push record records)))
           (eikonal.harness.native.host:context-emit
            host 'session/event session (tool-call 1 500 "c1" "read"))
           (eikonal.harness.native.host:context-emit
            host 'session/event session (tool-result 2 507 "c1"))
           (is (= 1 (length records)))
           (let ((record (first records)))
             (is (= 7 (getf record :duration-ms)))
             (is (string= "read" (getf record :tool)))
             (is (string= "metrics-live" (getf record :session-id)))))
      (eikonal.harness.native.host:dispose-context host))))
