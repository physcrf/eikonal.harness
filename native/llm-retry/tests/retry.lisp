;;;; retry.lisp --- provider-routed request retry decisions

(in-package #:eikonal.harness.native.llm-retry/tests)

(in-suite retry-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun normal-policy (&key (max-retries 2) (retryable-codes #("RATE_LIMIT" "SERVER"))
                           (initial-delay-ms 500) (max-delay-ms 10000) (jitter-ratio 0))
  "A normal policy, the original's `normalConfig` helper."
  (resolve-retry-policy (list :mode :normal
                              :max-retries max-retries
                              :retryable-codes retryable-codes
                              :backoff (list :initial-delay-ms initial-delay-ms
                                             :max-delay-ms max-delay-ms
                                             :jitter-ratio jitter-ratio))
                        "retry test provider retryPolicy"))

(defun always-policy (&key (initial-delay-ms 500) (max-delay-ms 10000) (jitter-ratio 0))
  "An always policy, the original's `alwaysConfig` helper."
  (resolve-retry-policy (list :mode :always
                              :backoff (list :initial-delay-ms initial-delay-ms
                                             :max-delay-ms max-delay-ms
                                             :jitter-ratio jitter-ratio))
                        "retry test provider retryPolicy"))

(defun llm-failure (&key (message "busy") (code "RATE_LIMIT") status provider-retry-after-ms)
  "One provider-neutral failure, with only the stated members."
  (let ((failure (list :message message :code code)))
    (when status (setf failure (append failure (list :status status))))
    (when provider-retry-after-ms
      (setf failure (append failure (list :provider-retry-after-ms provider-retry-after-ms))))
    failure))

(defun payload (&key (turn 1) (step 1) (provider "mock") (failure (llm-failure)) policy
                     (signal (eikonal.harness.util.timeout:make-abort-signal)))
  "One failed-attempt payload."
  (list :turn turn :step step :provider provider :failure failure
        :retry-policy policy :signal signal))

(defun harness (&key (records (list nil)) (delays (list nil)) (warnings (list nil))
                     random (waiting t) lifetime)
  "A self-consistent environment.

An appended `llm/retry` record feeds the retry state, so consecutive calls on one
harness count a chain the way a session projection would.  RECORDS, DELAYS, and
WARNINGS are boxes the test reads after the fact; WAITING is what the wait
answers, and NIL is a wait the request cancelled."
  (let ((table (make-hash-table :test 'equal)))
    (list :state-of (lambda (key) (gethash key table))
          :append (lambda (name data)
                    (push (cons name data) (car records))
                    (when (eq name +retry-event+)
                      (setf (gethash (retry-state-key (getf data :provider)
                                                      (getf data :policy-key))
                                     table)
                            (list :retry (getf data :retry)
                                  :retry-id (getf data :retry-id))))
                    nil)
          :delay (lambda (milliseconds signal)
                   (declare (ignore signal))
                   (push milliseconds (car delays))
                   waiting)
          :warn (lambda (control &rest arguments)
                  (push (apply #'format nil control arguments) (car warnings))
                  nil)
          :lifetime (or lifetime (eikonal.harness.util.timeout:make-abort-signal))
          :random (or random (lambda () 0)))))

(defun recorded (box name)
  "The data of every record NAME in BOX, oldest first."
  (loop for (record-name . data) in (reverse (car box))
        when (eq record-name name) collect data))

(defun decisions (environment payloads next)
  "RECOVER-REQUEST-ERROR for every payload, in order."
  (mapcar (lambda (payload) (recover-request-error environment payload next)) payloads))

(defun delegating ()
  "A downstream continuation that answers the delegation it was given."
  (lambda () (list :kind :delegated)))

;;; ---------------------------------------------------------------------------
;;; Delegation
;;; ---------------------------------------------------------------------------

(test delegates-when-no-policy-served-the-request
  (let* ((records (list nil))
         (environment (harness :records records)))
    (is (equal (list :kind :delegated)
               (recover-request-error environment
                                      (payload :failure (llm-failure) :policy nil)
                                      (delegating))))
    (is (null (car records)))))

(test delegates-a-failure-the-policy-does-not-retry
  (let* ((records (list nil))
         (delays (list nil))
         (environment (harness :records records :delays delays)))
    (is (equal (list :kind :delegated)
               (recover-request-error environment
                                      (payload :failure (llm-failure :message "bad key" :code "AUTH")
                                               :policy (normal-policy))
                                      (delegating))))
    (is (null (car records)))
    (is (null (car delays)))))

(test delegates-when-a-normal-chain-reached-its-budget
  (let* ((records (list nil))
         (environment (harness :records records))
         (policy (normal-policy :max-retries 2))
         (next (delegating)))
    (is (equal (list :kind :retry) (recover-request-error environment (payload :policy policy) next)))
    (is (equal (list :kind :retry) (recover-request-error environment (payload :policy policy) next)))
    (is (equal (list :kind :delegated)
               (recover-request-error environment (payload :policy policy) next)))
    (is (= 2 (length (recorded records +retry-event+))))))

(test delegates-an-over-ceiling-instruction-under-a-normal-policy
  (let* ((records (list nil))
         (environment (harness :records records)))
    (is (equal (list :kind :delegated)
               (recover-request-error
                environment
                (payload :failure (llm-failure :provider-retry-after-ms 10001)
                         :policy (normal-policy))
                (delegating))))
    (is (null (car records)))))

;;; ---------------------------------------------------------------------------
;;; One scheduled retry
;;; ---------------------------------------------------------------------------

(test schedules-a-retry-and-records-the-wait-before-it
  (let* ((records (list nil))
         (delays (list nil))
         (environment (harness :records records :delays delays))
         (policy (normal-policy))
         (failure (llm-failure :status 429)))
    (is (equal (list :kind :retry)
               (recover-request-error environment (payload :failure failure :policy policy)
                                      (delegating))))
    (is (equal (list 500) (car delays)))
    ;; The scheduled wait is durable before the wait starts, and the attempt that
    ;; follows it is durable after.
    (is (equal (list +retry-event+ +retry-started-event+)
               (mapcar #'car (reverse (car records)))))
    (let ((data (first (recorded records +retry-event+))))
      (is (stringp (getf data :retry-id)))
      (is (equal (list :retry-id (getf data :retry-id)
                       :turn 1 :step 1 :provider "mock" :mode :normal
                       :policy-key (retry-policy-key policy)
                       :retry 1 :max-retries 2 :delay-ms 500
                       :failure failure)
                 data)))
    (is (equal (list :retry-id (getf (first (recorded records +retry-event+)) :retry-id)
                     :turn 1 :step 1 :retry 1)
               (first (recorded records +retry-started-event+))))))

(test keeps-one-retry-identity-across-a-chain
  (let* ((records (list nil))
         (environment (harness :records records))
         (policy (normal-policy))
         (next (delegating)))
    (decisions environment (list (payload :policy policy) (payload :policy policy)) next)
    (let ((ids (mapcar (lambda (data) (getf data :retry-id))
                       (recorded records +retry-event+))))
      (is (= 2 (length ids)))
      (is (stringp (first ids)))
      (is (equal (first ids) (second ids))))
    (is (equal (list 1 2) (mapcar (lambda (data) (getf data :retry))
                                  (recorded records +retry-event+))))))

(test counts-from-zero-when-the-policy-changed
  ;; The state is keyed by the route and the policy, so a route whose policy was
  ;; replaced starts a fresh budget and a fresh identity.
  (let* ((records (list nil))
         (environment (harness :records records))
         (next (delegating)))
    (recover-request-error environment (payload :policy (always-policy :initial-delay-ms 1
                                                                       :max-delay-ms 1))
                           next)
    (recover-request-error environment (payload :policy (always-policy :initial-delay-ms 3
                                                                       :max-delay-ms 3))
                           next)
    (let ((events (recorded records +retry-event+)))
      (is (equal (list 1 1) (mapcar (lambda (data) (getf data :retry)) events)))
      (is (equal (list 1 3) (mapcar (lambda (data) (getf data :delay-ms)) events)))
      (is (not (equal (getf (first events) :policy-key) (getf (second events) :policy-key))))
      (is (not (equal (getf (first events) :retry-id) (getf (second events) :retry-id)))))))

(test honours-a-provider-instruction-that-fits-the-ceiling
  (let* ((records (list nil))
         (environment (harness :records records)))
    (recover-request-error
     environment
     (payload :failure (llm-failure :provider-retry-after-ms 2000)
              :policy (normal-policy :jitter-ratio 1))
     (delegating))
    (is (equal 2000 (getf (first (recorded records +retry-event+)) :delay-ms)))))

(test falls-back-to-local-backoff-for-an-over-ceiling-instruction-under-always
  (let* ((records (list nil))
         (environment (harness :records records :random (lambda () 1))))
    (recover-request-error
     environment
     (payload :failure (llm-failure :message "wait too long" :code "AUTH"
                                :provider-retry-after-ms 10)
              :policy (always-policy :initial-delay-ms 2 :max-delay-ms 4 :jitter-ratio 0.5))
     (delegating))
    (is (= 3 (getf (first (recorded records +retry-event+)) :delay-ms)))))

(test keeps-always-mode-unbounded
  (let* ((records (list nil))
         (environment (harness :records records :random (lambda () 1)))
         (policy (always-policy :initial-delay-ms 1 :max-delay-ms 4 :jitter-ratio 0.1))
         (next (delegating)))
    (decisions environment (list (payload :policy policy) (payload :policy policy)
                                 (payload :policy policy) (payload :policy policy))
               next)
    (let ((events (recorded records +retry-event+)))
      (is (equal (list 1 2 3 4) (mapcar (lambda (data) (getf data :retry)) events)))
      (is (equal (list 1.1 2.2 4 4) (mapcar (lambda (data) (getf data :delay-ms)) events)))
      ;; Always mode has no ceiling to record.
      (is (every (lambda (data) (null (getf data :max-retries))) events)))))

;;; ---------------------------------------------------------------------------
;;; The downstream policy
;;; ---------------------------------------------------------------------------

(test runs-the-downstream-policy-first-and-lets-its-retry-decision-win
  (let* ((records (list nil))
         (environment (harness :records records)))
    (is (equal (list :kind :retry)
               (recover-request-error environment
                                      (payload :failure (llm-failure :message "auth" :code "AUTH")
                                               :policy (always-policy))
                                      (lambda () (list :kind :retry)))))
    (is (null (car records)))))

(test contains-a-downstream-failure-and-falls-back-to-always-retry
  (let* ((records (list nil))
         (warnings (list nil))
         (environment (harness :records records :warnings warnings)))
    (is (equal (list :kind :retry)
               (recover-request-error environment
                                      (payload :failure (llm-failure :message "auth" :code "AUTH")
                                               :policy (always-policy :initial-delay-ms 1
                                                                      :max-delay-ms 1))
                                      (lambda () (error "downstream recovery failed")))))
    (is (equal (list 1) (mapcar (lambda (data) (getf data :delay-ms))
                                (recorded records +retry-event+))))
    (is (search "always policy ignored a downstream recovery failure"
                (first (car warnings))))
    (is (search "downstream recovery failed" (first (car warnings))))))

(test a-normal-policy-never-runs-the-downstream-policy
  (let* ((called 0)
         (environment (harness)))
    (recover-request-error environment
                           (payload :failure (llm-failure :message "bad key" :code "AUTH")
                                    :policy (normal-policy))
                           (lambda () (incf called) (list :kind :delegated)))
    (is (= 1 called))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(test returns-nothing-when-the-wait-was-cancelled
  (let* ((records (list nil))
         (environment (harness :records records :waiting nil)))
    (is (null (recover-request-error environment (payload :policy (normal-policy))
                                     (delegating))))
    ;; The scheduled wait is durable; the attempt after it is not.
    (is (equal (list +retry-event+) (mapcar #'car (car records))))))

(test returns-nothing-when-the-request-already-aborted
  (dolist (policy (list (normal-policy) (always-policy)))
    (let* ((records (list nil))
           (delays (list nil))
           (environment (harness :records records :delays delays))
           (signal (eikonal.harness.util.timeout:make-abort-signal)))
      (eikonal.harness.util.timeout:abort-signal-abort signal "cancelled")
      (is (null (recover-request-error environment
                                       (payload :failure (llm-failure) :policy policy :signal signal)
                                       (delegating))))
      (is (null (car records)))
      (is (null (car delays))))))

(test an-abort-outranks-the-always-downstream-policy
  ;; Under :ALWAYS an already-aborted request does not run the downstream strategy
  ;; at all, so the continuation is never reached.
  (let* ((records (list nil))
         (called nil)
         (environment (harness :records records))
         (signal (eikonal.harness.util.timeout:make-abort-signal)))
    (eikonal.harness.util.timeout:abort-signal-abort signal "cancelled")
    (is (null (recover-request-error
               environment
               (payload :failure (llm-failure) :policy (always-policy) :signal signal)
               (lambda () (setf called t) (list :kind :delegated)))))
    (is (null called))))

(test returns-nothing-when-the-owner-aborted
  (let* ((records (list nil))
         (lifetime (eikonal.harness.util.timeout:make-abort-signal))
         (environment (harness :records records :lifetime lifetime)))
    (eikonal.harness.util.timeout:abort-signal-abort lifetime "plugin disposed")
    (is (null (recover-request-error environment (payload :policy (normal-policy))
                                     (delegating))))
    (is (null (car records)))))

;;; ---------------------------------------------------------------------------
;;; The delay and the policy key
;;; ---------------------------------------------------------------------------

(test jitters-the-local-delay-around-one-and-bounds-it
  (let ((policy (normal-policy :jitter-ratio 0.1)))
    (is (= 450 (local-delay policy 1 (lambda () 0))))
    (is (= 550 (local-delay policy 1 (lambda () 1))))
    ;; The delay doubles per attempt, so the second attempt starts from twice the
    ;; first and the upper jitter bound of the first attempt is the lower of the
    ;; second.
    (is (= 900 (local-delay policy 2 (lambda () 0))))
    (is (= 1100 (local-delay policy 2 (lambda () 1)))))
  ;; The lower jitter bound can reach zero, which the original pins.
  (is (= 0 (local-delay (normal-policy :initial-delay-ms 1 :max-delay-ms 1 :jitter-ratio 1)
                        1 (lambda () 0))))
  ;; Jitter can push the product past the ceiling, which clamps it again.
  (let ((policy (always-policy :initial-delay-ms 1 :max-delay-ms 4 :jitter-ratio 0.1)))
    (is (= 1.1 (local-delay policy 1 (lambda () 1))))
    (is (= 2.2 (local-delay policy 2 (lambda () 1))))
    (is (= 4 (local-delay policy 3 (lambda () 1))))
    (is (= 4 (local-delay policy 4 (lambda () 1))))))

(test caps-the-backoff-exponent
  ;; The delay doubles per attempt up to the ceiling, and the exponent stops
  ;; growing at 1024 so that a long chain stays a finite computation.
  (let ((policy (normal-policy :max-retries 100000 :max-delay-ms 10000)))
    (is (= 500 (local-delay policy 1 (lambda () 0))))
    (is (= 1000 (local-delay policy 2 (lambda () 0))))
    (is (= 8000 (local-delay policy 5 (lambda () 0))))
    (is (= 10000 (local-delay policy 6 (lambda () 0))))
    (is (= 10000 (local-delay policy 5000 (lambda () 0))))
    (is (= 10000 (local-delay policy 100000 (lambda () 0))))))

(test spells-the-policy-key-from-the-fields-that-matter
  (is (equal "(\"normal\" 2 (\"RATE_LIMIT\" \"SERVER\") 500 10000 0)"
             (retry-policy-key (normal-policy))))
  (is (equal "(\"always\" 500 10000 0)"
             (retry-policy-key (always-policy))))
  ;; The codes are sorted, so one that lists the same set in another order is the
  ;; same policy; everything the delay or the budget depends on is in the key.
  (is (equal (retry-policy-key (normal-policy :retryable-codes #("SERVER" "RATE_LIMIT")))
             (retry-policy-key (normal-policy :retryable-codes #("RATE_LIMIT" "SERVER")))))
  (is (not (equal (retry-policy-key (normal-policy :max-retries 3))
                  (retry-policy-key (normal-policy :max-retries 2)))))
  (is (not (equal (retry-policy-key (normal-policy :initial-delay-ms 700))
                  (retry-policy-key (normal-policy :initial-delay-ms 500)))))
  (is (not (equal (retry-policy-key (normal-policy :jitter-ratio 0.1))
                  (retry-policy-key (normal-policy :jitter-ratio 0)))))
  ;; JavaScript has one number type, so an integral float and an integer spell the
  ;; same key.
  (is (equal (retry-policy-key (normal-policy :initial-delay-ms 500))
             (retry-policy-key (normal-policy :initial-delay-ms 500.0)))))
