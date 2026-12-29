;;;; metrics.lisp --- derived session metrics handed to a pluggable sink
;;;;
;;;; The records are derived, not copied: a tool record carries the tool name and
;;;; call id, the wall time between its durable `tool/call' and `tool/result' rows,
;;;; the error bit and the structured failure code/name; a token record carries
;;;; the four usage counters and the provider/model; a turn record carries the
;;;; closed turn's duration and reason kind; a retry record carries the provider,
;;;; retry number and failure category.  No record carries arguments, output,
;;;; message text, or a system prompt, so a sink cannot leak credentials through
;;;; a metric.
;;;;
;;;; The duration is the durable row clock, not the tool body's own execution
;;;; time.  A parallel group appends every call row before any body starts and
;;;; commits its result rows in model order, so the derived duration is an upper
;;;; bound that also covers scheduling and head-of-line waits.

(in-package #:eikonal.harness.native.metrics)

;;; ---------------------------------------------------------------------------
;;; The collector
;;; ---------------------------------------------------------------------------

(defstruct (session-metrics
            (:constructor %make-session-metrics (&key sink))
            (:copier nil))
  "One session-event fold that answers derived records to SINK."
  (sink nil :type (or null function))
  ;; (SESSION-ID . CALL-ID) -> (:name :turn :step :time) of the open call.
  (calls (make-hash-table :test #'equal))
  ;; (SESSION-ID . TURN) -> the durable turn/start time.
  (turns (make-hash-table :test #'equal))
  ;; SESSION-ID -> the latest (:prompt-version :tools-version :model-version).
  (versions (make-hash-table :test #'equal))
  ;; (SESSION-ID . CALL-ID) -> the measured tool-body duration in milliseconds.
  (timings (make-hash-table :test #'equal)))

(defun %function-designator-p (value)
  "Whether VALUE can be FUNCALLed as a function."
  (or (functionp value)
      (and (symbolp value)
           (fboundp value)
           (null (macro-function value)))))

(defun make-session-metrics (&key sink)
  "A collector whose derived records go to SINK.

SINK is a function designator, or NIL to collect nothing."
  (unless (or (null sink) (%function-designator-p sink))
    (error 'type-error :datum sink :expected-type '(or null function)))
  (%make-session-metrics :sink (and sink (coerce sink 'function))))

(defun %emit (metrics record)
  "Hand RECORD to METRICS's sink when it has one; answer RECORD either way."
  (let ((sink (session-metrics-sink metrics)))
    (when sink (funcall sink record)))
  record)

(defun %elapsed-ms (start end)
  "END minus START in milliseconds, or NIL when either time is absent."
  (when (and (numberp start) (numberp end))
    (- end start)))

(defun %call-key (session-id call-id)
  (cons session-id call-id))

(defun %turn-key (session-id turn)
  (cons session-id turn))

;;; ---------------------------------------------------------------------------
;;; Per-event observation
;;; ---------------------------------------------------------------------------

(defun %observe-tool-call (metrics session-id event)
  "Remember the call row's time and identity until its result arrives."
  (setf (gethash (%call-key session-id (tool-call-event-call-id event))
                 (session-metrics-calls metrics))
        (list :name (tool-call-event-name event)
              :turn (tool-call-event-turn event)
              :step (tool-call-event-step event)
              :time (event-time event))))

(defun %observe-tool-result (metrics session-id event)
  "Emit the finished tool record and forget the open call."
  (let* ((data (event-data event))
         (message (event-message event))
         (source (and message (message-source message)))
         (call-id (and source (message-source-call-id source)))
         (key (%call-key session-id call-id))
         (pending (gethash key (session-metrics-calls metrics)))
         (timing (gethash key (session-metrics-timings metrics)))
         (error-info (getf data :error))
         (error-p (or (not (null error-info))
                      (eq t (message-is-error message)))))
    (remhash key (session-metrics-calls metrics))
    (remhash key (session-metrics-timings metrics))
    (%emit metrics
           (append (list :kind :tool
                         :session-id session-id
                         :turn (getf data :turn)
                         :step (getf data :step)
                         :tool (getf pending :name)
                         :call-id call-id
                         :duration-ms (%elapsed-ms (getf pending :time)
                                                   (event-time event))
                         :error error-p)
                   (when timing
                     (list :body-duration-ms timing))
                   (when error-info
                     (append (list :failure-code (getf error-info :code))
                             (when (getf error-info :name)
                               (list :failure-name (getf error-info :name)))))))))

(defun %observe-tool-timing (metrics session-id event)
  "Remember the measured tool-body duration until its result record is built."
  (let ((data (event-data event)))
    (setf (gethash (%call-key session-id (getf data :call-id))
                   (session-metrics-timings metrics))
          (getf data :duration-ms))))

(defun %observe-assistant-message (metrics session-id event)
  "Emit one token record when the assistant message states usage."
  (let* ((data (event-data event))
         (usage (getf data :usage))
         (message (event-message event))
         (source (and message (message-source message)))
         (versions (gethash session-id (session-metrics-versions metrics))))
    (when usage
      (let ((input (or (getf usage :input-tokens) 0))
            (output (or (getf usage :output-tokens) 0))
            (cache-read (or (getf usage :cache-read-tokens) 0))
            (cache-write (or (getf usage :cache-write-tokens) 0)))
        (%emit metrics
               (append (list :kind :tokens
                             :session-id session-id
                             :turn (getf data :turn)
                             :step (getf data :step)
                             :provider (and source (message-source-provider source))
                             :model (and source (message-source-model source))
                             :input-tokens input
                             :output-tokens output
                             :cache-read-tokens cache-read
                             :cache-write-tokens cache-write
                             :total-tokens (+ input output cache-read cache-write))
                       (when versions
                         (list :prompt-version
                               (getf versions :prompt-version)
                               :tools-version
                               (getf versions :tools-version)))))))))

(defun %observe-request-versions (metrics session-id event)
  "Remember and emit the prompt, tools, and model labels of one request."
  (let* ((data (event-data event))
         (labels (list :prompt-version (getf data :prompt-version)
                       :tools-version (getf data :tools-version)
                       :model-version (getf data :model-version))))
    (setf (gethash session-id (session-metrics-versions metrics)) labels)
    (%emit metrics
           (append (list :kind :versions :session-id session-id) labels))))

(defun %observe-turn-start (metrics session-id event)
  "Remember the turn's durable start time."
  (setf (gethash (%turn-key session-id (getf (event-data event) :turn))
                 (session-metrics-turns metrics))
        (event-time event)))

(defun %observe-turn-end (metrics session-id event)
  "Emit the closed turn's duration and reason kind."
  (let* ((data (event-data event))
         (turn (getf data :turn))
         (key (%turn-key session-id turn))
         (start (gethash key (session-metrics-turns metrics)))
         (reason (getf data :reason)))
    (remhash key (session-metrics-turns metrics))
    (%emit metrics
           (list :kind :turn
                 :session-id session-id
                 :turn turn
                 :duration-ms (%elapsed-ms start (event-time event))
                 :reason-kind (getf reason :kind)))))

(defun %observe-retry (metrics session-id event)
  "Emit the retry's provider, budget and failure category."
  (let* ((data (event-data event))
         (failure (getf data :failure)))
    (%emit metrics
           (append (list :kind :retry
                         :session-id session-id
                         :turn (getf data :turn)
                         :step (getf data :step)
                         :provider (getf data :provider)
                         :mode (getf data :mode)
                         :retry (getf data :retry)
                         :max-retries (getf data :max-retries)
                         :delay-ms (getf data :delay-ms))
                   ;; A retry's failure is a provider-failure plist; a condition
                   ;; carries no code here, so only a plist contributes a label.
                   (when (listp failure)
                     (append (list :failure-code (getf failure :code))
                             (when (getf failure :name)
                               (list :failure-name (getf failure :name)))))))))

;;; ---------------------------------------------------------------------------
;;; The feed
;;; ---------------------------------------------------------------------------

(defun session-metrics-observe (metrics session-id event)
  "Fold one durable EVENT of SESSION-ID into METRICS.

EVENT may be a typed event or its wire plist.  Returns METRICS."
  (handle-event
   event
   (lambda (typed)
     (case (event-type typed)
       (:tool/call (%observe-tool-call metrics session-id typed))
       (:tool/timing (%observe-tool-timing metrics session-id typed))
       (:tool/result (%observe-tool-result metrics session-id typed))
       (:assistant/message (%observe-assistant-message metrics session-id typed))
       (:request/versions (%observe-request-versions metrics session-id typed))
       (:turn/start (%observe-turn-start metrics session-id typed))
       (:turn/end (%observe-turn-end metrics session-id typed))
       (:llm/retry (%observe-retry metrics session-id typed))
       (t nil))))
  metrics)

(defun attach-session-metrics (context sink)
  "Hand SINK one derived record for every session/event on CONTEXT's bus.

The listener is global because it sits on the root diagnostic and sessions are
emitted through their own carrier scopes.  Answers the disposer CONTEXT-ON
returned; disposing CONTEXT removes the listener too."
  (let ((collector (make-session-metrics :sink sink)))
    (context-on
     context 'session/event
     (lambda (session event)
       (session-metrics-observe collector (session-id session) event))
     :global t)))
