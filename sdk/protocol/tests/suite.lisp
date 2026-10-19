;;;; suite.lisp --- the transport's cases
;;;;
;;;; Port of `sdk/protocol/tests/transport.spec.ts'.  Two endpoints are wired over
;;;; a crossed pipe pair, and each case drives frames through them exactly as a
;;;; subprocess backend drives a child: one reader thread per endpoint, requests
;;;; that block for their answer, and raw frames where a case needs a peer the
;;;; transport cannot produce.
;;;;
;;;; The adaptations are stated once here rather than repeated:
;;;;
;;;;   * `await new Promise(resolve => setTimeout(resolve, 10))' has no
;;;;     counterpart: a request BLOCKS until it is answered, so the only waiting a
;;;;     case needs is for a notification, which WAIT-UNTIL polls with a bound;
;;;;   * a response is settled by the reader thread, so a case that aborts or
;;;;     closes while a request is pending runs it on a helper thread and reads the
;;;;     condition it captured;
;;;;   * the ids a request mints are random, so the two cases that answer a raw
;;;;     frame stub RANDOM-UUID for a known id.

(in-package #:eikonal.harness.sdk.protocol/tests)

(def-suite transport-suite
  :description "The newline-delimited JSON-RPC transport: framing, correlation, failures, and closure.")

(in-suite transport-suite)

;;; ---------------------------------------------------------------------------
;;; The fixture
;;; ---------------------------------------------------------------------------

(defun %binary-input (fd name)
  "FD as the binary, unbuffered stream an endpoint reads octets from."
  (sb-sys:make-fd-stream fd :input t :element-type '(unsigned-byte 8)
                            :buffering :none :name name))

(defun %text-output (fd name)
  "FD as the character, unbuffered stream an endpoint writes frames to."
  (sb-sys:make-fd-stream fd :output t :element-type 'character
                            :external-format :utf-8
                            :buffering :none :name name))

(defun transport-pair ()
  "Two crossed endpoints: A's output is B's input and B's output is A's.

Answers `(values A B)'.  A case closes an endpoint (or its output stream) to end
the other's input."
  (multiple-value-bind (a-read a-write) (sb-posix:pipe)
    (multiple-value-bind (b-read b-write) (sb-posix:pipe)
      (values (make-json-rpc-line-transport (%binary-input b-read "a input")
                                            (%text-output a-write "a output"))
              (make-json-rpc-line-transport (%binary-input a-read "b input")
                                            (%text-output b-write "b output"))))))

(defmacro with-transport-pair ((a b) &body body)
  "Run BODY over two started endpoints, closing both and both streams afterwards.

Both ends of each pipe are closed so the reader threads reach end-of-file and end;
a case that closes a stream itself only has to tolerate the second close."
  `(multiple-value-bind (,a ,b) (transport-pair)
     (unwind-protect
          (progn (json-rpc-line-transport-start ,a)
                 (json-rpc-line-transport-start ,b)
                 ,@body)
       (ignore-errors (json-rpc-line-transport-close ,a))
       (ignore-errors (json-rpc-line-transport-close ,b))
       (ignore-errors (close (json-rpc-line-transport-input ,a)))
       (ignore-errors (close (json-rpc-line-transport-input ,b)))
       (ignore-errors (close (json-rpc-line-transport-output ,a)))
       (ignore-errors (close (json-rpc-line-transport-output ,b))))))

(defun wait-until (predicate &optional (timeout-ms 2000))
  "Wait until PREDICATE answers non-NIL, answering whether it did.

A notification has no answer to block on, so the only way to observe one is to
poll; the bound keeps a lost frame from hanging the suite."
  (let ((deadline (+ (get-internal-real-time)
                     (* (/ timeout-ms 1000) internal-time-units-per-second))))
    (loop
      (when (funcall predicate) (return t))
      (when (> (get-internal-real-time) deadline) (return nil))
      (sleep 0.005))))

(defun raw-write (transport text)
  "Write TEXT verbatim into TRANSPORT's output, as a peer with its own writer would."
  (let ((output (json-rpc-line-transport-output transport)))
    (write-string text output)
    (write-char #\Newline output)
    (finish-output output)))

(defun call-in-thread (function)
  "Run FUNCTION on a helper thread and answer a function that joins for its result.

The result is `(values VALUE CONDITION)': exactly one is stated, so a case can
assert the failure a blocking call settled with."
  (let ((done (sb-thread:make-semaphore))
        (value nil)
        (condition nil))
    (sb-thread:make-thread
     (lambda ()
       (handler-case (setf value (funcall function))
         (error (caught) (setf condition caught)))
       (sb-thread:signal-semaphore done))
     :name "transport case caller")
    (lambda ()
      (sb-thread:wait-on-semaphore done)
      (values value condition))))

(defun read-raw-line (transport)
  "Read one newline-terminated frame from TRANSPORT's input, as text."
  (let ((input (json-rpc-line-transport-input transport))
        (octets (make-array 256 :element-type '(unsigned-byte 8)
                                :adjustable t :fill-pointer 0)))
    (loop for octet = (read-byte input nil :eof)
          until (eq octet :eof)
          do (if (= octet 10)
                 (return)
                 (vector-push-extend octet octets)))
    (sb-ext:octets-to-string octets :external-format '(:utf-8 :replacement #\?))))

(defun scripted-error-peer (transport error-json)
  "Answer one request frame with an error frame carrying ERROR-JSON.

The peer is a thread reading TRANSPORT's input directly, which is how a case drives
an answer the transport itself cannot produce — an error `data' payload, or an
error whose members are the wrong types.  Its id comes off the request, so no case
depends on the id a request mints."
  (sb-thread:make-thread
   (lambda ()
     (let* ((frame (json-parse (read-raw-line transport)))
            (id (json-object-field frame "id")))
       (raw-write transport
                  (format nil "{\"jsonrpc\":\"2.0\",\"id\":~s,\"error\":~a}"
                          id error-json))))
   :name "scripted JSON-RPC peer"))

;;; ---------------------------------------------------------------------------
;;; Framing and correlation
;;; ---------------------------------------------------------------------------

(test bidirectional-requests-and-notifications-cross-the-wire
  (with-transport-pair (a b)
    ;; The handlers run on the transport's reader thread, where FiveAM's own
    ;; dynamic state is not bound, so a case records what it saw and asserts here.
    (let ((notifications '())
          (requests '()))
      (json-rpc-line-transport-on-request
       a
       (lambda (method params)
         (push (list method params) requests)
         (list :echoed params)))
      (json-rpc-line-transport-on-notification
       b
       (lambda (method params) (push (list method params) notifications)))
      (let ((answer (json-rpc-line-transport-request b "echo" (list :value 42))))
        (is (= 42 (json-object-field (json-object-field answer "echoed") "value"))))
      (is (string= "echo" (first (first requests))))
      (is (= 42 (json-object-field (second (first requests)) "value")))
      (json-rpc-line-transport-notify a "session.status"
                                      (list :session-id "main" :status "idle"))
      (json-rpc-line-transport-notify a "heartbeat")
      (is (wait-until (lambda () (= 2 (length notifications)))))
      (let ((received (reverse notifications)))
        (is (string= "session.status" (first (first received))))
        (is (string= "main" (json-object-field (second (first received)) "session-id")))
        (is (string= "idle" (json-object-field (second (first received)) "status")))
        ;; A notification with no params normalizes to the empty object, exactly
        ;; as an absent params member does.
        (is (string= "heartbeat" (first (second received))))
        (is (eq +empty-object+ (second (second received))))))))

(test a-peer-error-frame-keeps-its-wire-code
  (with-transport-pair (a b)
    (json-rpc-line-transport-on-request
     a (lambda (method params)
         (declare (ignore method params))
         (error "handler boom")))
    (let ((failure (handler-case (progn (json-rpc-line-transport-request b "explode" +empty-object+) nil)
                     (error (condition) condition))))
      (is (typep failure 'json-rpc-response-error))
      (is (= -32603 (json-rpc-response-error-code failure)))
      (is (string= "handler boom" (json-rpc-response-error-message failure)))
      (is (null (json-rpc-response-error-data failure))))))

(test a-missing-request-handler-refuses-the-method
  (with-transport-pair (a b)
    ;; A has no request handler at all.
    (let ((failure (handler-case (progn (json-rpc-line-transport-request b "nowhere" +empty-object+) nil)
                     (error (condition) condition))))
      (is (typep failure 'json-rpc-response-error))
      (is (= -32601 (json-rpc-response-error-code failure)))
      (is (search "method not found: nowhere" (json-rpc-response-error-message failure))))))

(test multibyte-text-survives-the-wire
  (with-transport-pair (a b)
    (json-rpc-line-transport-on-request
     a
     (lambda (method params)
       (declare (ignore method params))
       (list :text "中文 — ünïcödé 🙂")))
    (let ((answer (json-rpc-line-transport-request b "echo" +empty-object+)))
      (is (string= "中文 — ünïcödé 🙂" (json-object-field answer "text"))))))

(test non-object-params-collapse-and-a-handler-less-notification-is-dropped
  (with-transport-pair (a b)
    (let ((seen '()))
      (json-rpc-line-transport-on-request
       b (lambda (method params) (push (list method params) seen) +empty-object+))
      ;; An array params member normalizes to the empty object.
      (raw-write a "{\"jsonrpc\":\"2.0\",\"id\":\"raw-1\",\"method\":\"probe\",\"params\":[1,2]}")
      (is (wait-until (lambda () (= 1 (length seen)))))
      (is (string= "probe" (first (first seen))))
      (is (eq +empty-object+ (second (first seen))))
      ;; A notification with no handler is dropped without disturbing the reader.
      (raw-write a "{\"jsonrpc\":\"2.0\",\"method\":\"quiet\"}")
      (raw-write a "{\"jsonrpc\":\"2.0\",\"id\":\"raw-2\",\"method\":\"probe\",\"params\":{\"a\":1}}")
      (is (wait-until (lambda () (= 2 (length seen)))))
      (is (= 1 (json-object-field (second (first seen)) "a"))))))

(test malformed-frames-are-ignored
  (with-transport-pair (a b)
    (let ((seen '()))
      (json-rpc-line-transport-on-notification
       b (lambda (method params) (push (list method params) seen)))
      (raw-write a "not json at all")
      (raw-write a "[]")
      (raw-write a "   {\"jsonrpc\":\"2.0\",\"method\":\"after\"}   ")
      (is (wait-until (lambda () (= 1 (length seen)))))
      (is (string= "after" (first (first seen)))))))

(test a-response-that-matches-no-pending-request-is-ignored
  (with-transport-pair (a b)
    (json-rpc-line-transport-on-request
     a (lambda (method params) (declare (ignore method params)) (list :ok t)))
    (raw-write a "{\"jsonrpc\":\"2.0\",\"id\":\"req_nobody\",\"result\":{\"ignored\":true}}")
    ;; The endpoint keeps working afterwards.
    (is (eq t (json-object-field (json-rpc-line-transport-request b "echo" +empty-object+)
                                 "ok")))))

(test a-malformed-error-frame-uses-the-fallback-message
  ;; Only the requesting endpoint's reader runs; a scripted peer answers, so the
  ;; endpoint under test never answers its own request.
  (multiple-value-bind (a b) (transport-pair)
    (unwind-protect
         (progn
           (json-rpc-line-transport-start b)
           ;; The peer answers with an error whose members are the wrong types.
           (scripted-error-peer a "{\"code\":\"nope\"}")
           (let ((failure (handler-case
                              (progn (json-rpc-line-transport-request b "explode" +empty-object+)
                                     nil)
                            (error (condition) condition))))
             (is (typep failure 'json-rpc-response-error))
             (is (null (json-rpc-response-error-code failure)))
             (is (string= "JSON-RPC error" (json-rpc-response-error-message failure)))))
      (ignore-errors (json-rpc-line-transport-close b))
      (ignore-errors (close (json-rpc-line-transport-input a)))
      (ignore-errors (close (json-rpc-line-transport-input b)))
      (ignore-errors (close (json-rpc-line-transport-output a)))
      (ignore-errors (close (json-rpc-line-transport-output b))))))

(test structured-error-data-survives
  (multiple-value-bind (a b) (transport-pair)
    (unwind-protect
         (progn
           (json-rpc-line-transport-start b)
           (scripted-error-peer
            a
            (concatenate 'string
                         "{\"code\":-32000,\"message\":\"refused\","
                         "\"data\":{\"reason\":\"quota\"}}"))
           (let ((failure (handler-case
                              (progn (json-rpc-line-transport-request b "explode" +empty-object+)
                                     nil)
                            (error (condition) condition))))
             (is (typep failure 'json-rpc-response-error))
             (is (= -32000 (json-rpc-response-error-code failure)))
             (is (string= "refused" (json-rpc-response-error-message failure)))
             (is (string= "quota"
                          (json-object-field (json-rpc-response-error-data failure)
                                             "reason")))))
      (ignore-errors (json-rpc-line-transport-close b))
      (ignore-errors (close (json-rpc-line-transport-input a)))
      (ignore-errors (close (json-rpc-line-transport-input b)))
      (ignore-errors (close (json-rpc-line-transport-output a)))
      (ignore-errors (close (json-rpc-line-transport-output b))))))

;;; ---------------------------------------------------------------------------
;;; Abandonment
;;; ---------------------------------------------------------------------------

(test a-pre-aborted-request-never-reaches-the-peer
  (with-transport-pair (a b)
    (let ((called nil)
          (signal (make-abort-signal)))
      (json-rpc-line-transport-on-request
       a (lambda (method params) (declare (ignore method params)) (setf called t) t))
      (abort-signal-abort signal "too late")
      (let ((failure (handler-case
                         (progn (json-rpc-line-transport-request b "echo" +empty-object+ signal)
                                nil)
                     (error (condition) condition))))
        (is (typep failure 'json-rpc-transport-error))
        (is (eq :aborted (json-rpc-transport-error-code failure)))
        (is (search "too late" (json-rpc-transport-error-message failure)))
        (sleep 0.05)
        (is (null called))))))

(test an-abandoned-request-rises-with-the-signal-s-reason
  ;; Only the requesting endpoint's reader runs, so nothing can answer before the
  ;; abandonment and the abort is the only outcome.
  (multiple-value-bind (a b) (transport-pair)
    (unwind-protect
         (progn
           (json-rpc-line-transport-start b)
           (let* ((signal (make-abort-signal))
                  (caller (call-in-thread
                           (lambda ()
                             (json-rpc-line-transport-request b "echo" +empty-object+ signal)))))
             (sleep 0.05)
             (abort-signal-abort signal (make-condition 'simple-error
                                                        :format-control "caller gave up"))
             (multiple-value-bind (value condition) (funcall caller)
               (declare (ignore value))
               ;; A condition reason is signalled unchanged, as upstream re-throws
               ;; an Error reason.
               (is (typep condition 'simple-error))
               (is (search "caller gave up" (princ-to-string condition))))))
      (ignore-errors (json-rpc-line-transport-close b))
      (ignore-errors (close (json-rpc-line-transport-input a)))
      (ignore-errors (close (json-rpc-line-transport-input b)))
      (ignore-errors (close (json-rpc-line-transport-output a)))
      (ignore-errors (close (json-rpc-line-transport-output b))))))

;;; ---------------------------------------------------------------------------
;;; Closure and output failures
;;; ---------------------------------------------------------------------------

(test pending-requests-fail-when-the-input-ends
  ;; A never reads and so never answers; closing its writer ends B's input.
  (multiple-value-bind (a b) (transport-pair)
    (unwind-protect
         (progn
           (json-rpc-line-transport-start b)
           (let ((caller (call-in-thread
                          (lambda () (json-rpc-line-transport-request b "echo" +empty-object+)))))
             (sleep 0.05)
             (close (json-rpc-line-transport-output a))
             (multiple-value-bind (value condition) (funcall caller)
               (declare (ignore value))
               (is (typep condition 'json-rpc-transport-error))
               (is (eq :closed (json-rpc-transport-error-code condition)))
               (is (search "input closed" (json-rpc-transport-error-message condition))))))
      (ignore-errors (json-rpc-line-transport-close b))
      (ignore-errors (close (json-rpc-line-transport-input a)))
      (ignore-errors (close (json-rpc-line-transport-input b)))
      (ignore-errors (close (json-rpc-line-transport-output b))))))

(test pending-requests-fail-when-the-transport-closes
  ;; A never reads and so never answers; closing B itself fails the request.
  (multiple-value-bind (a b) (transport-pair)
    (unwind-protect
         (progn
           (json-rpc-line-transport-start b)
           (let ((caller (call-in-thread
                          (lambda () (json-rpc-line-transport-request b "echo" +empty-object+)))))
             (sleep 0.05)
             (json-rpc-line-transport-close b)
             (multiple-value-bind (value condition) (funcall caller)
               (declare (ignore value))
               (is (typep condition 'json-rpc-transport-error))
               (is (eq :closed (json-rpc-transport-error-code condition)))
               (is (search "transport closed" (json-rpc-transport-error-message condition))))))
      (ignore-errors (close (json-rpc-line-transport-input a)))
      (ignore-errors (close (json-rpc-line-transport-input b)))
      (ignore-errors (close (json-rpc-line-transport-output a)))
      (ignore-errors (close (json-rpc-line-transport-output b))))))

(test a-write-failure-rejects-the-request
  (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
    (let ((input (%binary-input read-fd "write failure input"))
          (output (%text-output write-fd "write failure output")))
      (let ((transport (make-json-rpc-line-transport input output)))
        (json-rpc-line-transport-start transport)
        (close output)
        (json-rpc-line-transport-on-request transport (lambda (method params)
                                                        (declare (ignore method params))
                                                        t))
        (let ((failure (handler-case
                           (progn (json-rpc-line-transport-notify transport "one") nil)
                         (error (condition) condition))))
          (is (typep failure 'json-rpc-transport-error))
          (is (eq :write (json-rpc-transport-error-code failure))))
        (json-rpc-line-transport-close transport)
        (ignore-errors (close input))))))

(test flush-is-a-barrier-over-an-empty-write
  (with-transport-pair (a b)
    (let ((seen '()))
      (json-rpc-line-transport-on-notification
       b (lambda (method params) (push (list method params) seen)))
      (json-rpc-line-transport-notify a "one")
      (json-rpc-line-transport-flush a)
      (is (wait-until (lambda () (= 1 (length seen))))))))

(test start-and-close-are-idempotent-and-close-is-safe-first
  (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
    (let ((transport (make-json-rpc-line-transport
                      (%binary-input read-fd "idempotence input")
                      (%text-output write-fd "idempotence output"))))
      ;; Close before start, twice, and start after close.
      (json-rpc-line-transport-close transport)
      (json-rpc-line-transport-close transport)
      (is (json-rpc-line-transport-closed-p transport))
      (json-rpc-line-transport-start transport)
      (is (not (json-rpc-line-transport-started-p transport)))
      (ignore-errors (close (json-rpc-line-transport-output transport))))))

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'transport-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness SDK wire protocol Common Lisp port~%" passed)
    (unless passed
      (error "The harness SDK wire protocol test suite failed."))
    passed))
