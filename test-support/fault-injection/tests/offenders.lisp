;;;; offenders.lisp --- the first four P4 behavioral fault cases
;;;;
;;;; Each case arms one fault and drives the real boundary the P4 conversion
;;;; changed.  The assertions are about behavior, not about wording:
;;;;
;;;;   1. native.llm                  a provider 500 is a typed failure chunk,
;;;;                                  and a handler can substitute or retry
;;;;   2. native.session-persistence-jsonl
;;;;                                  corruption is refused (header) or repaired
;;;;                                  with a typed reason (committed row)
;;;;   3. native.session-persistence-jsonl
;;;;                                  ENOSPC is classified and RETRY-APPEND
;;;;                                  lands the same batch; ABORT-APPEND is an
;;;;                                  explicit terminal outcome
;;;;   4. native.host                 a disconnected PTY makes the entry fail
;;;;                                  with a typed cause, and RETRY-SERVICE
;;;;                                  recovers once it reconnects; SKIP-SERVICE
;;;;                                  is the other explicit degradation

(in-package #:eikonal.harness.test-support.fault-injection/tests)

(in-suite fault-injection-suite)

;;; ---------------------------------------------------------------------------
;;; 1. Provider 500 at the LLM service
;;; ---------------------------------------------------------------------------

(defun fault-finish (chunks)
  "The terminal `:finish' chunk of CHUNKS, or NIL."
  (find :finish chunks :key (lambda (chunk) (getf chunk :type))))

(test a-provider-500-is-a-typed-failure-a-handler-can-replace
  (let* ((fault (make-fault-injection))
         (ctx (make-context :name "fault-llm")))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (llm-register-adapter ctx (list +fault-provider+)
                          (make-provider-failing-adapter fault))
    (inject-provider-failure fault 500)
    ;; The default outcome is one terminal error chunk that names the provider's
    ;; status.  It is not NIL and it does not escape as a raw adapter condition.
    (let* ((chunks (llm-stream ctx (fault-request)))
           (finish (fault-finish chunks)))
      (is (vectorp chunks))
      (is (eq :error (getf (getf finish :reason) :kind)))
      (let ((failure (getf (getf finish :reason) :failure)))
        (is (= 500 (getf failure :status)))
        (is (string= "PROVIDER_ERROR" (getf failure :code)))))
    ;; A handler sees the typed signal before projection and can replace the
    ;; whole result with a chunk vector it owns.
    (let ((seen nil)
          (fallback (vector (list :type :finish :reason (list :kind :stop)))))
      (let ((result
              (handler-bind
                  ((provider-request-failed
                     (lambda (condition)
                       (setf seen condition)
                       (invoke-restart 'use-fallback-chunks fallback))))
                (llm-stream ctx (fault-request)))))
        (is (eq fallback result))
        (is (typep seen 'provider-request-failed))
        (is (= 500 (getf (provider-request-failed-failure seen) :status)))))
    ;; The retry restart re-runs the request from the waterfall; once the fault
    ;; is cleared the second attempt answers the healthy script.
    (let* ((before (fault-injection-provider-attempts fault))
           (retried nil)
           (chunks
             (handler-bind
                 ((provider-request-failed
                    (lambda (condition)
                      (declare (ignore condition))
                      (unless retried
                        (setf retried t)
                        (clear-provider-failure fault)
                        (invoke-restart 'retry-model-request)))))
               (llm-stream ctx (fault-request)))))
      (is (eq :stop (getf (getf (fault-finish chunks) :reason) :kind)))
      (is (= 2 (- (fault-injection-provider-attempts fault) before))))))

;;; ---------------------------------------------------------------------------
;;; 2. JSONL corruption
;;; ---------------------------------------------------------------------------

(test jsonl-corruption-is-an-explicit-refusal-not-a-silent-nil
  (let* ((fault (make-fault-injection))
         (fixture (make-jsonl-fixture)))
    (unwind-protect
         (let ((backend (jsonl-fixture-backend fixture)))
           ;; A corrupt header is refused through two typed layers: the seam's
           ;; corruption condition, whose cause is the format's own refusal.
           (write-fault-log backend (fault-header "header-corrupt" "/work") (fault-log))
           (inject-jsonl-corruption fault :header)
           (corrupt-jsonl-log fault backend "header-corrupt")
           (let ((failure (signalled-condition
                           (lambda ()
                             (session-persistence-open backend "header-corrupt" :read)))))
             (is (typep failure 'session-persistence-corruption-error))
             (is (typep (session-persistence-corruption-error-cause failure)
                        'session-log-corruption-error)))
           ;; A complete unparsable row after the committed prefix is not a crash
           ;; tail: the write open reports it as COMMITTED-EVENT-ERROR, serves the
           ;; committed prefix, and truncates the bad bytes on the next write.
           (write-fault-log backend (fault-header "row-corrupt" "/work") (fault-log))
           (inject-jsonl-corruption fault :committed-row)
           (corrupt-jsonl-log fault backend "row-corrupt")
           (let ((writer (session-persistence-open backend "row-corrupt" :write)))
             (let ((reason (eikonal.harness.native.session-persistence-jsonl::%handle-truncate-reason
                            writer)))
               (is (typep reason 'committed-event-error))
               (is (search "unparsable committed event" (princ-to-string reason))))
             (session-handle-append writer (fault-second-turn))
             (session-handle-close writer))
           (is (equal '(0 1 2 3) (read-seqs backend "row-corrupt")))
           (is (not (search "{not json" (artifact-text backend "row-corrupt")))))
      (dispose-jsonl-fixture fixture))))

;;; ---------------------------------------------------------------------------
;;; 3. Disk-full at the JSONL append boundary
;;; ---------------------------------------------------------------------------

(test jsonl-disk-full-is-classified-and-retry-append-lands-the-batch
  (let* ((fault (make-fault-injection))
         (storage (make-fault-storage fault))
         (handle (make-jsonl-session-handle
                  storage "disk-full" (fault-header "disk-full") :write
                  :cursor 0 :materialized nil :inherited-event-count 0)))
    ;; Without a handler the append fails as a typed disk-full condition and no
    ;; event is recorded — the failure never turns into a silent NIL.
    (inject-disk-full fault :writes 1)
    (let ((failure (signalled-condition
                    (lambda () (session-handle-append handle (fault-log))))))
      (is (typep failure 'jsonl-disk-full-error))
      (is (eql sb-posix:enospc (jsonl-append-failed-error-errno failure)))
      (is (null (fault-storage-events storage))))
    ;; RETRY-APPEND re-runs the identical batch once space is available.
    (inject-disk-full fault :writes 1)
    (let ((retries 0))
      (handler-bind ((jsonl-disk-full-error
                       (lambda (condition)
                         (declare (ignore condition))
                         (incf retries)
                         (invoke-restart 'retry-append))))
        (session-handle-append handle (fault-log)))
      (is (= 1 retries))
      (is (equal '(0 1)
                 (mapcar (lambda (event) (getf event :seq))
                         (fault-storage-events storage)))))
    ;; ABORT-APPEND declines recovery as its own terminal condition, carrying the
    ;; classified failure, rather than reporting success.
    (inject-disk-full fault :writes 1)
    (let ((aborted (signalled-condition
                    (lambda ()
                      (handler-bind ((jsonl-disk-full-error
                                       (lambda (condition)
                                         (declare (ignore condition))
                                         (invoke-restart 'abort-append))))
                        (session-handle-append handle (fault-second-turn)))))))
      (is (typep aborted 'jsonl-append-aborted-error))
      (is (typep (jsonl-append-aborted-error-cause aborted) 'jsonl-disk-full-error))
      ;; Still only the first batch: the aborted attempt committed nothing.
      (is (equal '(0 1)
                 (mapcar (lambda (event) (getf event :seq))
                         (fault-storage-events storage)))))))

;;; ---------------------------------------------------------------------------
;;; 4. PTY disconnect at the host loader
;;; ---------------------------------------------------------------------------

(define-service pty-backed-service ()
  ((terminal :initarg :terminal :reader pty-backed-service-terminal)))

(defmethod activate ((service pty-backed-service))
  (subprocess-terminal-write (pty-backed-service-terminal service) "ping")
  service)

(define-hosted-service pty-backed-service (host config)
  :terminal (getf config :terminal))

(defun pty-row (pty)
  "One loader row naming the PTY-backed service."
  (list :id "pty" :name :pty-backed-service :config (list :terminal pty)))

(test a-pty-disconnect-is-a-typed-loader-failure-that-retry-service-recovers
  (let* ((fault (make-fault-injection :pty-disconnected-p t))
         (pty (make-fault-pty fault))
         (host (make-context :name "fault-pty"))
         (seen nil)
         (retried nil)
         (tree
           (handler-bind
               ((entry-mount-failed
                  (lambda (condition)
                    (setf seen condition)
                    (unless retried
                      (setf retried t)
                      (fault-pty-reconnect pty)
                      (invoke-restart 'retry-service)))))
             (mount-tree host (list (pty-row pty))))))
    (is (typep seen 'entry-mount-failed))
    (is (eq :pty-backed-service (entry-mount-failed-name seen)))
    (let ((failure (entry-mount-failed-failure seen)))
      (is (typep failure 'service-activation-failed))
      (is (typep (service-activation-failed-cause failure) 'pty-session-exited-error)))
    (is (eq :active (entry-state (find-entry tree "pty"))))
    (is (= 2 (fault-injection-pty-write-attempts fault)))
    (is (null (eikonal.harness.native.host:inactive-entries tree))))
  ;; SKIP-SERVICE is the other documented answer: the entry is disabled, the
  ;; tree still settles, and the failure stays on the record rather than NIL.
  (let* ((fault (make-fault-injection :pty-disconnected-p t))
         (pty (make-fault-pty fault))
         (host (make-context :name "fault-pty-skip"))
         (seen nil)
         (tree
           (handler-bind
               ((entry-mount-failed
                  (lambda (condition)
                    (setf seen condition)
                    (invoke-restart 'skip-service))))
             (mount-tree host (list (pty-row pty))))))
    (is (typep seen 'entry-mount-failed))
    (is (eq :disabled (entry-state (find-entry tree "pty"))))
    (is (= 1 (fault-injection-pty-write-attempts fault)))))

;;; ---------------------------------------------------------------------------
;;; 5. Token-budget exhaustion at the agent loop
;;; ---------------------------------------------------------------------------
;;; The provider's token budget is the real seam: the adapter answers a
;;; `:MAX-TOKENS' finish, `%STEP' returns the same reason, and the turn closes as
;;; `turn/end :kind :max-tokens' while keeping the partial assistant message.
;;; The degradation is explicit; the failure never becomes NIL.

(defun fault-user-message (text)
  "One user message holding TEXT, attributed to the user."
  (encode-message
   (create-user-message (vector (list :type :text :text text))
                        (list :kind :user))))

(test token-budget-exhaustion-degrades-to-a-max-tokens-turn
  (let* ((fault (make-fault-injection))
         (ctx (make-context :name "fault-budget")))
    (eikonal.harness.test-support.agent-loop-testkit:mount-agent-loop-test-dependencies ctx)
    (llm-register-adapter ctx (list +fault-provider+)
                          (make-provider-failing-adapter fault))
    (let* ((harness (mount-agent-loop-test-harness ctx))
           (agent (harness.create harness "budget-exhausted"
                                  (list :provider +fault-provider+
                                        :model +fault-model+)))
           (session (agent-session agent)))
      (inject-token-budget-exhaustion fault)
      (agent-followup agent (fault-user-message "explain the plan"))
      (let* ((events (session-events session 0 nil :decode nil))
             (assistant (find :assistant/message events :key #'event-type))
             (turn-end (find :turn/end events :key #'event-type :from-end t)))
        ;; One model call spent the budget.
        (is (= 1 (fault-injection-provider-attempts fault)))
        ;; The turn closes with the documented degradation, not `:completed' and
        ;; not a silent NIL.
        (is (not (null turn-end)))
        (is (eq :max-tokens (getf (getf (event-data turn-end) :reason) :kind)))
        ;; The partial answer the provider already produced is durable.
        (is (not (null assistant)))
        (is (search "partial answer"
                    (princ-to-string (getf (event-data assistant) :message))))
        ;; A budget stop is not an agent/error.
        (is (null (find :agent/error events :key #'event-type)))))))
