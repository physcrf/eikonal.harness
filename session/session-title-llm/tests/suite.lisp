;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixture mounts the LLM seam and the session store and registers one
;;;; scripted adapter, which is what the original's `RecordingAdapter' is: the
;;;; script is a raw chunk vector, so a case states exactly what the model
;;;; streamed.  There is no fake-timer harness here — the deadline is this port's
;;;; own signal — so the timeout cases use a cooperative adapter that waits for
;;;; the abort, or a delayed one that outlives the budget, in real time.

(in-package #:eikonal.harness.session.session-title-llm/tests)

(def-suite session-title-llm-suite
  :description "The shared model-backed title policy: route, framing, bounds, assembly, and the deadline.")

(in-suite session-title-llm-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun timeout-code-of (thunk)
  "The timeout code THUNK's refusal carries, or NIL."
  (let ((condition (signalled-condition thunk)))
    (and (typep condition 'timeout-reason)
         (timeout-reason-code condition))))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass scripted-adapter (llm-adapter)
  ((chunks :initarg :chunks :initform (vector) :accessor scripted-chunks)
   (sleep-seconds :initarg :sleep :initform nil :accessor scripted-sleep)
   (probe :initarg :probe :initform nil :accessor scripted-probe)
   (probe-result :initform nil :accessor scripted-probe-result)
   (requests :initform '() :accessor scripted-requests)))

(defmethod adapter-resolve-model ((adapter scripted-adapter) provider model &optional signal)
  (declare (ignore adapter signal))
  (list :provider provider :id model :name model))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (when (scripted-probe adapter)
    (setf (scripted-probe-result adapter) (funcall (scripted-probe adapter))))
  (push options (scripted-requests adapter))
  (when (scripted-sleep adapter)
    (sleep (scripted-sleep adapter)))
  (scripted-chunks adapter))

(defclass cooperative-adapter (llm-adapter)
  ()
  (:documentation
   "An adapter that waits for the request signal, as the original's cooperative one does.

It answers a plain stop once the deadline has aborted the signal, which is what
makes the caller's post-stream check the one that refuses the call."))

(defmethod adapter-resolve-model ((adapter cooperative-adapter) provider model &optional signal)
  (declare (ignore adapter signal))
  (list :provider provider :id model :name model))

(defmethod adapter-stream ((adapter cooperative-adapter) options &key on-chunk)
  (declare (ignore adapter))
  (let ((signal (getf options :signal)))
    (unless signal (error "expected title request signal"))
    (loop repeat 2000
          until (abort-signal-aborted-p signal)
          do (sleep 0.001)))
  (vector (list :type :finish :reason (list :kind :stop))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0)

(defun mint (prefix)
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defun plug (ctx plugin &optional config)
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    fiber))

(defun store-of (ctx)
  (context-get ctx +sessions-service-name+))

(defun llm-context (&key chunks sleep probe (providers '("current-route")))
  "Mount the LLM seam and the session store, and register one scripted adapter."
  (let ((ctx (make-context)))
    (plug ctx 'llm-runtime)
    (plug ctx 'session-store)
    (let ((adapter (make-instance 'scripted-adapter
                                  :chunks (or chunks (vector))
                                  :sleep sleep
                                  :probe probe)))
      (llm-register-adapter ctx providers adapter)
      (values ctx adapter))))

(defun base-config (&rest overrides)
  "The deployment configuration every case starts from, with OVERRIDES applied."
  (let ((config (list :target-words 5
                      :target-cjk-characters 10
                      :max-input-bytes 1000
                      :max-output-tokens 32
                      :timeout-ms 1000)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf config key) value))
    config))

(defun user-message (text)
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :user)))

(defun append-user (session text)
  (session-append session :user/message (user-message text) :surface-op :append))

(defun make-request (ctx &key route (signal (make-abort-signal)))
  "Build one provider request over a fresh session holding two human messages."
  (let* ((session (session-store-create (store-of ctx) ctx (mint "title-call")))
         (first (append-user session "first prompt"))
         (second (append-user session "第二个问题")))
    (list :session session
          :messages (vector (list :seq (event-seq first) :text "first prompt")
                            (list :seq (event-seq second) :text "第二个问题"))
          :route route
          :signal signal)))

(defun request-event (session)
  "SESSION's last `session/title-llm-request' event, or NIL."
  (find :session/title-llm-request (session-events session)
        :key #'event-type :from-end t))

(defun success-chunks ()
  "The scripted stream that answers the CJK title with a plain stop."
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text "  五个字标题  ")
          (list :type :finish :reason (list :kind :stop))))

(defun finish-chunks (reason)
  (vector (list :type :finish :reason reason)))

(defun first-prompt-text (options)
  "The framed user text one request carried."
  (let* ((messages (getf options :messages))
         (content (getf (aref messages 0) :content)))
    (getf (aref content 0) :text)))

(defun generate (ctx request &optional (config (base-config)) (id "test-title-provider"))
  (generate-session-title-with-llm
   ctx (resolve-session-title-llm-config config) request
   (getf request :messages) id))

;;; ---------------------------------------------------------------------------
;;; The successful call
;;; ---------------------------------------------------------------------------

(test uses-the-logged-route-targets-framing-and-token-cap
  "The call records its exact request, frames both messages, and caps the output."
  (multiple-value-bind (ctx adapter) (llm-context :chunks (success-chunks))
    (let* ((request (make-request ctx :route (list :provider "current-route"
                                                   :model "current-model")))
           (session (getf request :session)))
      (setf (scripted-probe adapter)
            (lambda () (and (request-event session) t)))
      (let* ((result (generate ctx request))
             (options (first (scripted-requests adapter)))
             (event (request-event session))
             (data (event-data event)))
        (is (string= "五个字标题" (getf result :title)))
        (is (equalp (map 'vector (lambda (message) (getf message :seq))
                         (getf request :messages))
                    (getf result :message-seqs)))
        (is (equal (list :provider "current-route" :model "current-model")
                   (getf result :model)))
        (is (eq t (scripted-probe-result adapter)))
        (is (= 1 (length (scripted-requests adapter))))
        (is (string= "current-route" (getf options :provider)))
        (is (string= "current-model" (getf options :model)))
        (is (= 32 (getf options :max-tokens)))
        (is (string= (session-id session) (getf options :session-id)))
        (is (string= "session-title" (getf options :purpose)))
        (is (search "5 words" (getf options :system)))
        (is (search "10 CJK characters" (getf options :system)))
        (let ((prompt (first-prompt-text options)))
          (is (search "first prompt" prompt))
          (is (search "第二个问题" prompt)))
        (is (string= "test-title-provider" (getf data :title-provider)))
        (is (equalp (getf result :message-seqs) (getf data :message-seqs)))
        (is (equal (list :provider "current-route" :model "current-model")
                   (getf data :route)))
        (is (string= (getf options :system) (getf data :system)))
        (is (equalp (getf options :messages) (getf data :messages)))
        ;; The durable V4 row must carry a producer-owned kind; the released V3
        ;; `plugin' wrapper is refused by the format's row admission.
        (is (eq :dsh-session-title-llm
                (getf (getf (aref (getf data :messages) 0) :source) :kind)))
        (is (= 32 (getf data :max-tokens)))))))

(test paired-explicit-overrides-bound-the-framed-input-before-dispatch
  "An oversized framing is refused before anything is logged or dispatched."
  (multiple-value-bind (ctx adapter) (llm-context :chunks (success-chunks)
                                                           :providers '("explicit-route"))
    (let* ((oversized (make-request ctx))
           (selected (vector (aref (getf oversized :messages) 0)))
           (raw-bytes (length (sb-ext:string-to-octets
                               (getf (aref selected 0) :text)
                               :external-format :utf-8)))
           (config (base-config :provider "explicit-route" :model "explicit-model"
                                :max-input-bytes raw-bytes))
           (condition (signalled-condition
                       (lambda ()
                         (generate-session-title-with-llm
                          ctx (resolve-session-title-llm-config config)
                          oversized selected "test-title-provider")))))
      (is (typep condition 'session-title-llm-error))
      (is (search "exceeding maxInputBytes" (princ-to-string condition)))
      (is (null (scripted-requests adapter)))
      (is (null (request-event (getf oversized :session))))
      (let ((within (make-request ctx))
            (within-config (base-config :provider "explicit-route" :model "explicit-model")))
        (generate-session-title-with-llm
         ctx (resolve-session-title-llm-config within-config)
         within (vector (aref (getf within :messages) 0)) "test-title-provider")
        (let ((options (first (scripted-requests adapter))))
          (is (string= "explicit-route" (getf options :provider)))
          (is (string= "explicit-model" (getf options :model))))))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test requires-every-limit-and-a-complete-route-pair
  "Each missing, unknown, fractional, or half-stated field is refused."
  (is (signalled-with "configuration is required"
                      (lambda () (resolve-session-title-llm-config nil))))
  (is (signalled-with "configuration is required"
                      (lambda () (resolve-session-title-llm-config "invalid"))))
  (is (signalled-with "unknown config key \"extra\""
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :extra t)))))
  (is (signalled-with "targetWords must be a positive integer"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :target-words 0)))))
  (is (signalled-with "targetWords must be a positive integer"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :target-words 1.5)))))
  (is (signalled-with "provider and model must be supplied together"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :provider "only-provider")))))
  (is (signalled-with "provider and model must be supplied together"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :model "only-model")))))
  (is (signalled-with "overrides must be non-empty strings"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :provider "" :model "model")))))
  (is (signalled-with "overrides must be non-empty strings"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :provider "provider" :model "")))))
  (is (signalled-with "overrides must be non-empty strings"
                      (lambda () (resolve-session-title-llm-config
                                  (base-config :provider 1 :model "model")))))
  (is (not (signals-p (lambda () (resolve-session-title-llm-config (base-config)))))))

;;; ---------------------------------------------------------------------------
;;; Pre-dispatch refusals
;;; ---------------------------------------------------------------------------

(test rejects-an-absent-route-an-empty-selection-and-a-pre-aborted-caller
  "All three refusals happen before the adapter is reached."
  (multiple-value-bind (ctx adapter) (llm-context :chunks (success-chunks))
    (let ((config (base-config)))
      (let ((unrouted (make-request ctx)))
        (is (signalled-with "no logged request route"
                            (lambda ()
                              (generate-session-title-with-llm
                               ctx (resolve-session-title-llm-config config)
                               unrouted (getf unrouted :messages) "test-title-provider")))))
      (let ((empty (make-request ctx :route (list :provider "current-route"
                                                  :model "current-model"))))
        (is (signalled-with "at least one source message"
                            (lambda ()
                              (generate-session-title-with-llm
                               ctx (resolve-session-title-llm-config config)
                               empty (vector) "test-title-provider")))))
      (let* ((signal (make-abort-signal))
             (_ (abort-signal-abort
                 signal (make-condition 'session-title-llm-error
                                        :message "caller stopped")))
             (aborted (make-request ctx :signal signal
                                        :route (list :provider "current-route"
                                                     :model "current-model"))))
        (declare (ignore _))
        (is (signalled-with "caller stopped"
                            (lambda ()
                              (generate-session-title-with-llm
                               ctx (resolve-session-title-llm-config config)
                               aborted (getf aborted :messages) "test-title-provider")))))
      (is (null (scripted-requests adapter))))))

;;; ---------------------------------------------------------------------------
;;; Terminal finishes
;;; ---------------------------------------------------------------------------

(test preserves-terminated-failure-details
  "An error or aborted finish keeps the provider's message and code."
  (dolist (case (list (list :error "provider failed" "SERVER")
                      (list :aborted "provider aborted" "ABORTED")))
    (destructuring-bind (kind message code) case
      (multiple-value-bind (ctx adapter) (llm-context :chunks (finish-chunks
                                                               (list :kind kind
                                                                     :failure (list :message message
                                                                                    :code code))))
        (declare (ignore adapter))
        (let ((request (make-request ctx :route (list :provider "current-route"
                                                      :model "current-model"))))
          (let ((condition (signalled-condition (lambda () (generate ctx request)))))
            (is (typep condition 'llm-error))
            (is (string= message (harness-error-message condition)))
            (is (string= code (harness-error-code condition)))
            (is (not (null (request-event (getf request :session)))))))))))

(test rejects-max-tokens-tool-calls-and-an-unknown-finish
  "A terminal finish outside a plain stop is refused with its own sentence."
  (dolist (case (list (list (list :kind :max-tokens) "reached maxOutputTokens")
                      (list (list :kind :tool-calls) "unexpectedly requested a tool")
                      (list (list :kind :future-finish) "unsupported finish reason \"future-finish\"")))
    (destructuring-bind (reason fragment) case
      (multiple-value-bind (ctx adapter) (llm-context :chunks (finish-chunks reason))
        (declare (ignore adapter))
        (let ((request (make-request ctx :route (list :provider "current-route"
                                                      :model "current-model"))))
          (is (signalled-with fragment (lambda () (generate ctx request)))))))))

(test rejects-tool-call-blocks-and-a-successful-response-without-text
  "Output must be text, and it must not be empty."
  (let ((tool-script (vector (list :type :block-start :index 0 :block-type :tool-call)
                             (list :type :tool-call-delta :index 0 :id "title-tool"
                                   :name "unexpected" :arguments-delta "{}")
                             (list :type :finish :reason (list :kind :stop)))))
    (multiple-value-bind (ctx adapter) (llm-context :chunks tool-script)
      (declare (ignore adapter))
      (let ((request (make-request ctx :route (list :provider "current-route"
                                                    :model "current-model"))))
        (is (signalled-with "output must contain text only"
                            (lambda () (generate ctx request)))))))
  (let ((reasoning-script (vector (list :type :block-start :index 0 :block-type :reasoning)
                                  (list :type :reasoning-delta :index 0 :text "no final title")
                                  (list :type :finish :reason (list :kind :stop)))))
    (multiple-value-bind (ctx adapter) (llm-context :chunks reasoning-script)
      (declare (ignore adapter))
      (let ((request (make-request ctx :route (list :provider "current-route"
                                                    :model "current-model"))))
        (is (signalled-with "produced no text"
                            (lambda () (generate ctx request))))))))

;;; ---------------------------------------------------------------------------
;;; The deadline
;;; ---------------------------------------------------------------------------

(test a-cooperative-stream-is-aborted-at-the-configured-deadline
  "The deadline aborts the request signal a cooperative adapter waits on."
  (let ((ctx (make-context)))
    (plug ctx 'llm-runtime)
    (plug ctx 'session-store)
    (llm-register-adapter ctx '("current-route") (make-instance 'cooperative-adapter))
    (let ((request (make-request ctx :route (list :provider "current-route"
                                                  :model "current-model"))))
      (is (eq +session-title-timeout-code+
              (timeout-code-of
               (lambda () (generate ctx request (base-config :timeout-ms 10)))))))))

(test a-successful-stream-that-outlives-the-deadline-is-refused
  "A stream that completes after the budget is refused by the post-stream check."
  (multiple-value-bind (ctx adapter) (llm-context :chunks (success-chunks) :sleep 0.05)
    (declare (ignore adapter))
    (let ((request (make-request ctx :route (list :provider "current-route"
                                                  :model "current-model"))))
      (is (eq +session-title-timeout-code+
              (timeout-code-of
               (lambda () (generate ctx request (base-config :timeout-ms 10)))))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'session-title-llm-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session-title-llm Common Lisp port~%" passed)
    (unless passed
      (error "The harness session-title-llm test suite failed."))
    passed))
