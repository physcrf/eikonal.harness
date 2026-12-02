;;;; transport.lisp --- newline-delimited JSON-RPC 2.0 over byte streams
;;;;
;;;; Port of `sdk/protocol/src/transport.ts'.
;;;;
;;;; Frames with an `id' and a `method' are requests, an `id' alone is a response,
;;;; and a `method' alone is a notification.  Malformed lines are ignored; a
;;;; handler failure becomes an error frame.  The two frame ends are ordinary CL
;;;; streams: the input is binary (the octets a subprocess pipe or socket carries)
;;;; and the output is a character stream, so a caller hands over exactly what the
;;;; subprocess seam's handle holds.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A request is a blocking call, and a response settles a completion
;;;;     `request' answers a `Promise' there.  This port has no event loop, so the
;;;;     reader thread settles a JOB-COMPLETION and the caller blocks on it — the
;;;;     same stand-in EIKONAL.HARNESS.JOBS.JOBS documents for `Promise<JobOutcome>', which is
;;;;     why a protocol package depends on that vocabulary.
;;;;   A reader thread replaces the stream listeners
;;;;     `start' attaches `data'/'error'/'end' listeners.  The CL counterpart is
;;;;     one thread reading octets; `close' cannot detach a thread that is blocked
;;;;     in `read-byte' without destroying the stream, so it marks the transport
;;;;     closed — no further frame is dispatched and pending requests fail at
;;;;     once — and the reader ends when the stream does.  The streams stay the
;;;;     caller's, exactly as upstream promises.
;;;;   A frame is flushed as it is written
;;;;     `stream.write' hands the bytes to the host immediately; a CL stream is
;;;;     buffered, so every frame is followed by FINISH-OUTPUT — without it the
;;;;     peer would wait for a buffer that never fills.  FLUSH is therefore a
;;;;     write barrier over an empty barrier, and an output failure surfaces at
;;;;     the write rather than in a callback.
;;;;   An abort reason becomes a condition
;;;;     `abortError' re-throws an `Error' reason and stringifies anything else;
;;;;     the port signals a condition reason unchanged and wraps any other value
;;;;     in a transport error, the reading EIKONAL.HARNESS.SUBAGENT.TOOL-SUBAGENT uses for its
;;;;     own cancellation checks.
;;;;   Octets are read one at a time
;;;;     Node hands over whatever a chunk holds and the decoder spans chunk
;;;;     boundaries.  Reading octet by octet makes a torn UTF-8 sequence
;;;;     impossible by construction, so no spanning decoder is needed; a line is
;;;;     decoded only once its newline has arrived.

(in-package #:eikonal.harness.native.sdk-protocol)

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-condition json-rpc-response-error (error)
  ((code :initarg :code :initform nil :reader json-rpc-response-error-code)
   (data :initarg :data :initform nil :reader json-rpc-response-error-data)
   (message :initarg :message :initform "JSON-RPC error"
            :reader json-rpc-response-error-message))
  (:documentation
   "An error response frame, preserving the peer's wire code and optional data.

CODE is the peer's `error.code' when it stated a number, else NIL.  DATA is the
structured payload verbatim, which a consumer classifies on.")
  (:report (lambda (condition stream)
             (write-string (json-rpc-response-error-message condition) stream))))

(define-condition json-rpc-transport-error (error)
  ((code :initarg :code :reader json-rpc-transport-error-code)
   (message :initarg :message :initform nil :reader json-rpc-transport-error-message))
  (:documentation
   "A transport failure this module authors: a write that failed, a closed or
failing input, or an abandoned request.

CODE names the failure — `:write', `:closed', `:input', or `:aborted' — so a
consumer can tell a peer refusal from the channel itself failing.")
  (:report (lambda (condition stream)
             (write-string (or (json-rpc-transport-error-message condition)
                               "JSON-RPC transport failure")
                           stream))))

(defun %abort-condition (reason)
  "REASON as the condition an abandoned request fails with.

A condition reason is signalled unchanged, which is what upstream's
`reason instanceof Error' arm does; anything else is stringified into a transport
error."
  (if (typep reason 'condition)
      reason
      (make-condition 'json-rpc-transport-error
                      :code :aborted
                      :message (format nil "JSON-RPC request aborted: ~a" reason))))

;;; ---------------------------------------------------------------------------
;;; The endpoint
;;; ---------------------------------------------------------------------------

(defclass json-rpc-line-transport ()
  ((input :initarg :input :reader json-rpc-line-transport-input)
   (output :initarg :output :reader json-rpc-line-transport-output)
   (started-p :initform nil :accessor json-rpc-line-transport-started-p)
   (closed-p :initform nil :accessor json-rpc-line-transport-closed-p)
   (request-handler :initform nil :accessor json-rpc-line-transport-request-handler)
   (notification-handler :initform nil
                         :accessor json-rpc-line-transport-notification-handler)
   (pending :initform (make-hash-table :test #'equal) :reader %transport-pending)
   (lock :initform (eikonal.harness.threads:make-mutex :name "json-rpc pending")
         :reader %transport-lock)
   (reader :initform nil :accessor %transport-reader))
  (:documentation
   "One line-delimited JSON-RPC endpoint over caller-owned streams.

INPUT is a binary stream of octets and OUTPUT a character stream; the caller owns
both and disposes them, while this object owns only the frames.  START attaches
the reader, CLOSE stops dispatching and fails every pending request, and a request
blocks until its response, its abandonment, or the channel's end."))

(defun make-json-rpc-line-transport (input output)
  "One endpoint over INPUT (binary) and OUTPUT (character)."
  (make-instance 'json-rpc-line-transport :input input :output output))

;;; ---------------------------------------------------------------------------
;;; Writing frames
;;; ---------------------------------------------------------------------------

(defun %write-message (transport message)
  "Write MESSAGE as one JSON line and flush it.

Answers MESSAGE.  A write or flush failure is a JSON-RPC-TRANSPORT-ERROR, which a
request turns into its own rejection and a notification lets out."
  (handler-case
      (let ((output (json-rpc-line-transport-output transport)))
        (write-string (json-stringify message) output)
        (write-char #\Newline output)
        ;; The flush is the contract, not an optimization: a buffered CL stream
        ;; would hold a request until the peer answered a request it never saw.
        (finish-output output))
    (error (condition)
      (error (make-condition 'json-rpc-transport-error
                             :code :write
                             :message (format nil "JSON-RPC write failed: ~a" condition)))))
  message)

(defun %write-error (transport id code message)
  "Answer the request ID with a JSON-RPC error frame."
  (%write-message transport
                  (list :jsonrpc "2.0" :id id
                        :error (list :code code :message message))))

(defun %fail-pending (transport condition)
  "Fail every pending request with CONDITION and forget them."
  (let ((waiters '()))
    (eikonal.harness.threads:with-mutex ((%transport-lock transport))
      (maphash (lambda (id completion)
                 (declare (ignore id))
                 (push completion waiters))
               (%transport-pending transport))
      (clrhash (%transport-pending transport)))
    (dolist (completion waiters)
      (job-completion-fail completion condition))))

;;; ---------------------------------------------------------------------------
;;; Reading frames
;;; ---------------------------------------------------------------------------

(defun %decode-line (octets)
  "OCTETS as a UTF-8 line, replacing an ill-formed sequence rather than refusing.

A peer that sends ill-formed UTF-8 has already broken the protocol; the frame it
produced is refused as malformed JSON a moment later, and the decoder must not
turn that into a transport failure."
  (sb-ext:octets-to-string octets :external-format '(:utf-8 :replacement #\?)))

(defun %object-params (params)
  "JSON-RPC PARAMS as an object, which is this model's `{}' for anything else.

An array and a scalar collapse to the empty object, exactly as upstream's
`Array.isArray' test does."
  (if (json-object-p params) params +empty-object+))

(defun %handle-incoming-request (transport id method params)
  "Answer the peer's request ID through the installed handler.

Both a handler failure and a failed response write are contained: the first
becomes a `-32603' frame, and the second cannot — a channel that will not carry
the answer will not carry the diagnostic either, so it is left to the reader's own
end-of-input path rather than killing the reader thread."
  (let ((handler (json-rpc-line-transport-request-handler transport)))
    (handler-case
        (if (null handler)
            (%write-error transport id -32601 (format nil "method not found: ~a" method))
            (handler-case
                (%write-message transport
                                (list :jsonrpc "2.0" :id id
                                      :result (funcall handler method params)))
              (error (condition)
                (%write-error transport id -32603 (princ-to-string condition)))))
      (json-rpc-transport-error () nil))))

(defun %handle-incoming-response (transport id frame)
  "Settle the pending request ID answers, if one is still waiting."
  (let ((completion nil))
    (eikonal.harness.threads:with-mutex ((%transport-lock transport))
      (setf completion (gethash id (%transport-pending transport)))
      (when completion (remhash id (%transport-pending transport))))
    (when completion
      (multiple-value-bind (error-object present)
          (json-object-field frame "error")
        (if (and present (json-object-p error-object))
            (multiple-value-bind (message stated) (json-object-field error-object "message")
              (job-completion-fail
               completion
               (make-condition 'json-rpc-response-error
                               :code (let ((code (json-object-field error-object "code")))
                                       (and (numberp code) code))
                               :message (if (and stated (stringp message))
                                            message
                                            "JSON-RPC error")
                               :data (json-object-field error-object "data"))))
            (job-completion-settle completion (json-object-field frame "result")))))))

(defun %dispatch-frame (transport text)
  "Interpret one complete frame TEXT, ignoring anything that is not a frame."
  (let ((message (handler-case (json-parse text) (error () nil))))
    (when (consp message)
      (multiple-value-bind (id id-stated) (json-object-field message "id")
        (multiple-value-bind (method method-stated) (json-object-field message "method")
          (let ((has-id (and id-stated
                             (or (stringp id) (numberp id))))
                (has-method (and method-stated (stringp method))))
            (cond ((and has-id has-method)
                   (%handle-incoming-request transport id method
                                             (%object-params
                                              (json-object-field message "params"))))
                  (has-id
                   (%handle-incoming-response transport id message))
                  (has-method
                   (let ((handler (json-rpc-line-transport-notification-handler
                                   transport)))
                     (when handler
                       (funcall handler method
                                (%object-params
                                 (json-object-field message "params")))))))))))))

(defun %dispatch-line (transport octets)
  "Dispatch the frame OCTETS holds, if the transport is still reading."
  (when (json-rpc-line-transport-closed-p transport)
    (return-from %dispatch-line nil))
  (let ((text (string-trim '(#\Space #\Tab #\Return #\Newline)
                           (%decode-line octets))))
    (unless (zerop (length text))
      (%dispatch-frame transport text)))
  nil)

(defun %reader-loop (transport)
  "Read octets, frame lines, and dispatch each until the input ends.

A line is dispatched at its newline; a trailing unterminated line is dropped, and
end-of-file fails every pending request — the original's own reading of `end'."
  (let* ((input (json-rpc-line-transport-input transport))
         (line (make-array 256 :element-type '(unsigned-byte 8)
                               :adjustable t :fill-pointer 0)))
    (handler-case
        (loop for octet = (read-byte input nil :eof)
              until (eq octet :eof)
              do (if (= octet 10)
                     (progn (%dispatch-line transport (copy-seq line))
                            (setf (fill-pointer line) 0))
                     (vector-push-extend octet line)))
      (error (condition)
        (%fail-pending transport
                       (make-condition 'json-rpc-transport-error
                                       :code :input
                                       :message (format nil "JSON-RPC input failed: ~a"
                                                        condition)))
        (return-from %reader-loop nil)))
    (%fail-pending transport
                   (make-condition 'json-rpc-transport-error
                                   :code :closed
                                   :message "JSON-RPC input closed")))
  nil)

;;; ---------------------------------------------------------------------------
;;; The peer surface
;;; ---------------------------------------------------------------------------

(defun json-rpc-line-transport-start (transport)
  "Begin reading frames. Idempotent, and a closed transport stays closed."
  (unless (or (json-rpc-line-transport-started-p transport)
              (json-rpc-line-transport-closed-p transport))
    (setf (json-rpc-line-transport-started-p transport) t)
    (setf (%transport-reader transport)
          (eikonal.harness.threads:make-thread (lambda () (%reader-loop transport))
                                 :name "json-rpc line transport")))
  transport)

(defun json-rpc-line-transport-close (transport)
  "Stop dispatching and fail every pending request.

Safe before START, and idempotent.  The streams are left open for their owner:
the reader thread ends when the input does, and until then it reads octets nothing
dispatches."
  (setf (json-rpc-line-transport-closed-p transport) t)
  (%fail-pending transport
                 (make-condition 'json-rpc-transport-error
                                 :code :closed
                                 :message "JSON-RPC transport closed"))
  transport)

(defun json-rpc-line-transport-join (transport &optional (seconds 5))
  "Wait for the reader to end, answering whether it did.

A reader outlives `close' — it is blocked in `read-byte' until the input ends — and
an ended input is the caller's to produce.  This is what lets an owner that has
just ended its child's stream prove the reader is gone before the descriptor is
reused: a stale reader blocked on a closed descriptor would otherwise consume the
next stream's frames."
  (let ((reader (%transport-reader transport)))
    (if (null reader)
        t
        (not (eq :timeout (eikonal.harness.threads:join-thread reader :timeout seconds
                                                         :default :timeout))))))

(defun json-rpc-line-transport-on-request (transport handler)
  "Install HANDLER for incoming requests, replacing any prior one.

HANDLER is called with the method and its params object, and its answer becomes
the response `result'; a condition it signals becomes a `-32603' error frame."
  (setf (json-rpc-line-transport-request-handler transport) handler)
  transport)

(defun json-rpc-line-transport-on-notification (transport handler)
  "Install HANDLER for incoming notifications, replacing any prior one."
  (setf (json-rpc-line-transport-notification-handler transport) handler)
  transport)

(defun json-rpc-line-transport-request (transport method params &optional signal)
  "Send METHOD with PARAMS and block for its answer.

SIGNAL, when supplied, abandons the request: an abort removes the pending entry —
nothing is retained for a response that may never come — and the call rises with
the signal's own reason, or with a transport error when that reason is not a
condition.  Answers the peer's `result'."
  (when (and signal (abort-signal-aborted-p signal))
    (error (%abort-condition (abort-signal-reason signal))))
  (let* ((id (format nil "req_~a" (remove #\- (random-uuid))))
         (completion (make-job-completion))
         (unsubscribe nil))
    (eikonal.harness.threads:with-mutex ((%transport-lock transport))
      (setf (gethash id (%transport-pending transport)) completion))
    (when signal
      (setf unsubscribe
            (abort-signal-listen
             signal
             (lambda (reason)
               (let ((pending nil))
                 (eikonal.harness.threads:with-mutex ((%transport-lock transport))
                   (setf pending (gethash id (%transport-pending transport)))
                   (remhash id (%transport-pending transport)))
                 (when pending
                   (job-completion-fail pending (%abort-condition reason))))))))
    (unwind-protect
         (progn
           (handler-case
               (%write-message transport
                               (list :jsonrpc "2.0" :id id :method method :params params))
             (error (condition)
               (let ((pending nil))
                 (eikonal.harness.threads:with-mutex ((%transport-lock transport))
                   (setf pending (gethash id (%transport-pending transport)))
                   (remhash id (%transport-pending transport)))
                 (when pending (job-completion-fail pending condition)))
               (error condition)))
           (multiple-value-bind (value failure) (job-completion-await completion)
             (if failure (error failure) value)))
      (when unsubscribe (funcall unsubscribe))
      (eikonal.harness.threads:with-mutex ((%transport-lock transport))
        (remhash id (%transport-pending transport))))))

(defun json-rpc-line-transport-notify (transport method &optional params)
  "Send METHOD as a notification; an omitted PARAMS writes no `params' member."
  (%write-message transport
                  (if params
                      (list :jsonrpc "2.0" :method method :params params)
                      (list :jsonrpc "2.0" :method method)))
  transport)

(defun json-rpc-line-transport-flush (transport)
  "Wait for every earlier frame to reach the output stream.

Every frame is already flushed as it is written, so this is the barrier the
original's callback-completion offered without the callback."
  (finish-output (json-rpc-line-transport-output transport))
  transport)
