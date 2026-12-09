;;;; http.lisp --- the host's HTTP transport
;;;;
;;;; Upstream never names a transport.  `llm-deepseek' calls the platform's
;;;; `fetch' at every request it makes, and the port kept that as a value the
;;;; host supplies — a function of one request plist answering a response plist
;;;; (see `llm/llm-deepseek/src/http.lisp').  This system is that value, written
;;;; once, so that a host does not have to write one and so that the seam's
;;;; contract has an implementation to be tested against.
;;;;
;;;;   request   (:url "https://…" :method :post
;;;;              :headers ("authorization" "Bearer …" …)
;;;;              :body #(123 …))
;;;;   response  (:status 200 :headers ("content-type" "text/event-stream" …)
;;;;              :body "…")
;;;;
;;;; The keyword vocabulary above belongs to `llm-deepseek', and this system
;;;; repeats it rather than depending on that one: a utility may not depend on
;;;; an adapter, and the four request keys and three response keys are a shape,
;;;; not code.  The shape is asserted against the seam's own readers in this
;;;; system's test suite.
;;;;
;;;; Five decisions are worth recording, because each one is a place a reader
;;;; would expect the opposite.
;;;;
;;;; A redirect is not followed
;;;;   The original passes `redirect: "error"', so a 3xx reaches the caller as
;;;;   a status it can classify.  The library would follow one by default, so
;;;;   MAX-REDIRECTS is zero here and the caller sees the 3xx.
;;;;
;;;; A 4xx or 5xx is a response, not a failure
;;;;   The library signals a condition for any status from 400 up.  The seam's
;;;;   callers read the status themselves — a 429 is a quota answer carrying a
;;;;   `retry-after', a 400 is a request the provider rejected, and the Files API
;;;;   turns one into its own error with the provider's classification text — so
;;;;   the signal is caught and turned back into a response.  A host that did
;;;;   not do this would make every rejection look like a transport failure.
;;;;
;;;; A streamed body is asked whether it is ready, not whether it can be listened
;;;; on
;;;;   The batched read needs to know whether more octets have already arrived.
;;;;   The obvious `(listen stream)' is wrong for a body the library keeps alive:
;;;;   it wraps one in a class that implements no LISTEN, and the call fails with
;;;;   `no applicable method for SB-GRAY:STREAM-LISTEN' — a transport failure on
;;;;   an answer that was arriving.  `%INPUT-READY-PREDICATE' answers from the
;;;;   stream's own buffered state instead, and the chunked case is more prompt
;;;;   for it: CHUNGA's own LISTEN blocks to refill the chunk, so a piece could
;;;;   wait for a whole buffer before the caller saw it.
;;;;
;;;; The body is decoded here, not by the library
;;;;   The library decodes according to the charset the provider declares and
;;;;   falls back to octets when it cannot.  This port decodes as UTF-8 with
;;;;   errors suppressed, which is the one behavior the seam asks for: a
;;;;   response cut mid-character at the end is the host's to resolve, and the
;;;;   reply to a stream that died is its events and not a decoding failure.
;;;;
;;;; Three bounds, and the caller picks which one applies
;;;;   A caller that asks for the whole body is bounded as ONE EXCHANGE by
;;;;   `*REQUEST-DEADLINE-SECONDS*'.  There is still no cancellation: nothing here
;;;;   can interrupt a blocking write, so the bound is on how long the
;;;;   `http-request' caller waits (the call runs on its own thread) rather than on
;;;;   the call itself.  Without it a request whose peer stops reading hangs
;;;;   forever — the library bounds a connect and each read but NOT the
;;;;   request-body write, and that is the stall observed in production (a turn
;;;;   that never produced anything while the body write sat in `poll').
;;;;
;;;;   A caller that streams (`:ON-CHUNK' and/or `:IDLE-TIMEOUT-SECONDS') first
;;;;   gets the same phase bounded by `*STREAM-RESPONSE-START-TIMEOUT-SECONDS*' —
;;;;   the request-body write and the wait for the response head.  Once the head
;;;;   arrives it is bounded PER MESSAGE instead: the body is answered as it
;;;;   arrives, and the bound is the silence between pieces.  That is the
;;;;   provider's own `streamIdleTimeoutMs' (300 s by default), which the adapter
;;;;   reads from its connection and passes down; the whole-exchange bound would
;;;;   interrupt a long answer that is arriving steadily, which is the one shape a
;;;;   long generation has — and it used to kill one at exactly the bound and then
;;;;   retry it.  The start bound is deliberately shorter than the provider's:
;;;;   a request that never reached a status is not a generation.
;;;;
;;;; No request reuses a pooled connection
;;;;   The library keeps connections alive and reuses them with no liveness check, and
;;;;   a request-body write has no bound of its own.  A connection that a home router
;;;;   or a sleeping peer dropped while the editor sat idle therefore leaves the write
;;;;   parked in `poll' until the caller's bound expires: the turn produced no output
;;;;   at all, and it was retried after a backoff.  Every request discards the pool
;;;;   first, so it opens its own connection; the cost is one handshake per request,
;;;;   which is nothing beside the answer it carries.  A read error is also reported to
;;;;   the caller rather than left to kill the reader, which had the same shape: the
;;;;   caller waited out its bound because nothing was ever posted.
;;;;
;;;; The library is dexador, which is this ecosystem's HTTP client and already
;;;; carries the TLS, the compression and the chunked framing that a
;;;; hand-written socket would put in this file.  A body that arrives compressed
;;;; is decompressed before the binary request is answered — the library
;;;; decompresses on the `content-encoding' header, which it reads before it
;;;; decides whether to decode text — so what reaches the SSE framer is always
;;;; the text the provider meant to send, whether or not this system negotiated
;;;; the encoding.

(in-package #:eikonal.harness.util.http)

(defparameter *request-deadline-seconds* 300
  "How long one HTTP request may take before the transport gives up on it.

The library bounds a connect and each read, but not the write of the request body,
so a socket whose peer stops reading blocks the body write forever.  This bound is
the transport's own, applied to the whole exchange; it matches the provider row's
`streamIdleTimeoutMs' default (300 s) and its intent, and it is a `DEFPARAMETER'
rather than a per-call argument because the seam's `:fetch' is a function of one
request plist.  A host that wants another value binds or `SETF's it.  NIL disables
the bound, which is the pre-existing behavior and what a caller that wants to wait
indefinitely asks for.

A request that states `:ON-CHUNK' or `:IDLE-TIMEOUT-SECONDS' is not bounded by
this one: it is read as it arrives, and `:IDLE-TIMEOUT-SECONDS' is the silence
allowed between pieces.  A whole-exchange bound cannot express that, and applying
it to a stream is what interrupted long generations at exactly this many seconds.
The phase before that stream's response head — the request-body write and the
wait for the status line — is bounded separately by
`*STREAM-RESPONSE-START-TIMEOUT-SECONDS*'.")

(defparameter *stream-response-start-timeout-seconds* 30
  "How long a streaming request may wait for its response head before giving up.

This bounds the phase the provider's idle bound does not cover: writing the
request body and waiting for the status line and headers.  The library bounds a
connect and each read but not that write, so a peer that stops reading parks it
in `poll' with no bound of its own.  Once the head arrives the per-message idle
bound applies and this one is cleared, so a long answer that keeps sending is
never interrupted for taking long.  NIL disables the bound.

The default is deliberately shorter than `streamIdleTimeoutMs': a request that
has not even received a status is not a long generation, and waiting the whole
provider idle bound for it is what made a turn look stuck for five minutes.")

(defun %prohibited-header-character (text)
  "The first character of TEXT that a header may not carry, or NIL."
  (find-if (lambda (character)
             (or (char= character #\Return)
                 (char= character #\Newline)
                 (char= character #\Null)))
           text))

(defun %header (name value)
  "NAME and VALUE as a header, or refuse the request."
  (when (or (and (stringp name) (%prohibited-header-character name))
            (and (stringp value) (%prohibited-header-character value)))
    (error 'http-invalid-header-error :name name))
  (cons name value))

(defun %header-alist (headers)
  "HEADERS as the alist the library takes.

HEADERS is the seam's plist, so the names and values alternate in it.  Each pair
is checked on the way through, there being no earlier point at which a header is
seen whole."
  (loop for (name value) on headers by #'cddr
        collect (%header name value)))

(defun %request-content (body)
  "BODY as the library should send it.

The seam's body is octets, and the original's example is `#(123 …)' — a general
vector.  The library tells an octet vector from a general one by element type
and serializes what it does not recognize as a number as text, so a general
vector is coerced here rather than reaching the wire as decimal digits.  A
string is passed through, which is the shape a `application/x-www-form-urlencoded'
Files API call has."
  (cond ((null body) nil)
        ((stringp body) body)
        ((and (vectorp body)
              (not (typep body '(array (unsigned-byte 8) (*)))))
         (coerce body '(simple-array (unsigned-byte 8) (*))))
        (t body)))

(defun %response-headers (table)
  "TABLE as the seam's header plist.

The library answers a hash table of lower-case names, and a name a provider sent
more than once is the list of its values, which are joined the way the
specification says repeated fields are.  Names are left as the library spelled
them: the seam's reader compares without regard to case, which is what HTTP
requires, so no normalization is owed here."
  (let ((pairs '()))
    (maphash (lambda (name value)
               (push (cons name
                           (cond ((stringp value) value)
                                 ((listp value) (format nil "~{~a~^, ~}" value))
                                 (t (princ-to-string value))))
                     pairs))
             table)
    (loop for (name . value) in (nreverse pairs)
          append (list name value))))

(defun %declared-length (table)
  "TABLE's `content-length' as an integer, or NIL when it states none.

The library keys headers by lower-cased name and answers a list for a field a
provider sent more than once; a value that is not one decimal number is no length."
  (let ((value (gethash "content-length" table)))
    (when (stringp value)
      (parse-integer value :junk-allowed t))))

(defun %read-at-most (stream limit &optional signal)
  "At most LIMIT octets from STREAM, as a fresh vector.

Reading stops at LIMIT instead of draining the rest: the caller is bounding what
one response may cost, and the remainder belongs to a body it is about to refuse.

SIGNAL, when given, is checked between reads; an abort closes STREAM from its hook
(see %CAPPED-READ-STREAM), so the blocking read returns/errors and the next check
turns the failure into HTTP-REQUEST-ABORTED-ERROR rather than a transport error."
  (let ((buffer (make-array limit :element-type '(unsigned-byte 8)))
        (filled 0))
    ;; Byte-at-a-time while data is ready, polling when it is not: READ-SEQUENCE
    ;; on a socket waits for the whole requested count, so a body arriving in
    ;; pieces would block past the caller's abort (B2).  The poll is cheap and
    ;; only runs while the body is incomplete.
    (loop while (< filled limit)
          do (when (and signal
                        (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
               (error 'http-request-aborted-error
                      :reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
             (if (listen stream)
                 (let ((byte (read-byte stream nil nil)))
                   (if (null byte)
                       (return)
                       (progn (setf (aref buffer filled) byte) (incf filled))))
                 (sleep 0.005)))
    (subseq buffer 0 filled)))

(defun %capped-read-stream (stream max-bytes signal &key declared)
  "Read STREAM's body under MAX-BYTES, cancelling on SIGNAL.

Subscribes SIGNAL to close STREAM so a blocked read wakes up; an abort is reported
as HTTP-REQUEST-ABORTED-ERROR even when the blocked read surfaced first as an I/O
error.  Always closes STREAM and unsubscribes."
  (let ((unsubscribe
          (when signal
            (eikonal.harness.util.timeout:abort-signal-listen
             signal
             (lambda (reason)
               (declare (ignore reason))
               (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil)))))))
    (unwind-protect
         (handler-case
             (progn
               (when (and declared (> declared max-bytes))
                 (error 'http-response-too-large-error
                        :max-bytes max-bytes :declared declared))
               (%refuse-over-cap (%read-at-most stream (1+ max-bytes) signal)
                                 max-bytes))
           (error (condition)
             (if (and signal
                      (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
                 (error 'http-request-aborted-error
                        :reason (eikonal.harness.util.timeout:abort-signal-reason signal))
                 (error condition))))
      (when unsubscribe (funcall unsubscribe))
      (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil)))))

(defun %refuse-over-cap (body max-bytes)
  "Refuse BODY when the bounded read took one octet more than MAX-BYTES.

The read above leaves at most MAX-BYTES plus one octet, so a body that fits is no
longer than the bound and anything longer was cut.  That extra octet is what turns
a silent truncation into the same refusal a declared overrun gets, which is what
the returned body's length cannot say on its own: a caller that merely truncated
would answer half a document, and for a model-controlled URL the half is the point
of the bound."
  (when (> (length body) max-bytes)
    (error 'http-response-too-large-error :max-bytes max-bytes :declared nil))
  body)

(defun %discard-pooled-connections ()
  "Close every connection the library pooled, so the request that follows opens its own.

The library reuses a kept-alive connection with no liveness check, and a request body
write has no bound of its own: a connection that a home router or a sleeping peer
dropped while the editor sat idle leaves the write parked in `poll' until the caller's
bound expires, and the turn produces nothing at all before it is retried.  Discarding
the pool first costs one handshake per request and removes that whole class.  A
connection in use has already been taken out of the pool, so this never closes one that
another thread is reading."
  (dexador:clear-connection-pool))

(defun %capped-response (url method headers content max-bytes &key signal)
  "One request whose body is read at most MAX-BYTES plus one octet.

A declared `Content-Length' over the bound is refused before the body is read at
all, which is the original's `readCapped' shape; otherwise the extra octet is what
tells the caller its answer was cut, since the seam's own cap check then sees a body
one byte over.  Either way the transport never holds more than the bound.

Both arms refuse a live body the read had to cut: a status the library reports as
failed is no reason to take in a document that overran the bound, and the caller's
same condition then covers both shapes."
  (%discard-pooled-connections)
  (handler-case
      (multiple-value-bind (stream status response-headers)
          (dex:request url
                       :method (or method :get)
                       :headers headers
                       :content content
                       :max-redirects 0
                       :force-binary t
                       :want-stream t)
        (let ((declared (%declared-length response-headers)))
          (list :status status
                :headers (%response-headers response-headers)
                :body (%response-text
                       (%capped-read-stream stream max-bytes signal
                                            :declared declared)))))
    (dex:http-request-failed (condition)
      ;; The library raises this for every status from 400 up; its body is a stream
      ;; here, so it is read under the same bound and closed.
      (let ((stream (dex:response-body condition)))
        (list :status (dex:response-status condition)
              :headers (%response-headers (dex:response-headers condition))
              :body (if (streamp stream)
                        (%response-text
                         (%capped-read-stream stream max-bytes signal))
                        (%response-text stream)))))))

(defun %response-text (payload)
  "PAYLOAD as the text the seam carries.

A body that is already text is answered as it stands; octets are decoded as
UTF-8 with errors suppressed, so a truncated multi-byte sequence at the end
becomes a replacement character rather than a failure.  Nothing else is expected
— the library answers octets here because the request asked for binary — and an
absent body is the empty string rather than NIL, which is what a caller walks
with PARSE-SSE-FRAMES and what `response.text' answers."
  (cond ((null payload) "")
        ((stringp payload) payload)
        (t (babel:octets-to-string payload :encoding :utf-8 :errorp nil))))

(defun %call-with-deadline (seconds thunk &key on-timeout)
  "Call THUNK, answering its value; signal HTTP-REQUEST-TIMEOUT-ERROR after SECONDS.

THUNK runs on its own thread so the caller can wait for it with a bound: nothing
here can interrupt the library's blocking write, so a request that stalls is
abandoned to its thread and the caller gets a condition it can classify instead of
waiting forever.  A THUNK that signals re-signals unchanged on this thread, so a
caller sees exactly the condition it would have without the bound.  SECONDS of NIL
calls THUNK on this thread."
  (if (null seconds)
      (funcall thunk)
      ;; The request runs on its own thread so the caller can wait with a bound.
      ;; Threads do not inherit dynamic bindings, so the transport's own defaults
      ;; are captured on this thread and re-bound on that one: without the capture a
      ;; caller's `(let ((dexador:*default-proxy* nil)) ...)' — which the loopback
      ;; mock server and any proxy-aware deployment rely on — had no effect on the
      ;; request it wrapped, because the new thread read the global values.
      (let* ((proxy dexador:*default-proxy*)
             (read-timeout dexador:*default-read-timeout*)
             (connect-timeout dexador:*default-connect-timeout*)
             (not-verify-ssl dexador:*not-verify-ssl*)
             (verbose dexador:*verbose*)
             (outcome
              (eikonal.harness.threads:join-thread
               (eikonal.harness.threads:make-thread
                (lambda ()
                  (let ((dexador:*default-proxy* proxy)
                        (dexador:*default-read-timeout* read-timeout)
                        (dexador:*default-connect-timeout* connect-timeout)
                        (dexador:*not-verify-ssl* not-verify-ssl)
                        (dexador:*verbose* verbose))
                    ;; The tagged answer is what crosses the thread boundary: a
                    ;; closure writing an outer variable would be read before the
                    ;; write is guaranteed visible, and a `let' initial form cannot
                    ;; even see the bindings it would target.
                    (handler-case (list :ok (funcall thunk))
                      (error (condition) (list :failed condition)))))
                :name "dsh http request")
               :timeout seconds :default :timed-out)))
        (cond
          ((eq outcome :timed-out)
           ;; B2: give the abandoned request a way to end.  The thunk runs on its
           ;; own thread; a cancellation signal it watches (the capped body read)
           ;; can close the stream, so the thread unwinds instead of blocking
           ;; until the peer gives up.
           (when on-timeout (handler-case (progn (funcall on-timeout)) (error (condition) (declare (ignore condition)) nil)))
           (error 'http-request-timeout-error :seconds seconds))
          ((and (consp outcome) (eq (car outcome) :failed))
           (error (cadr outcome)))
          (t (cadr outcome))))))

(defun %call-with-start-deadline (seconds thunk)
  "Call THUNK, signalling SB-SYS:DEADLINE-TIMEOUT after SECONDS.

This is the bound for the part of a streaming request before its response head:
the request-body write and the wait for the status line and headers.  It ends as
soon as THUNK returns, so the body read that follows is governed by the
per-message idle bound instead.  NIL or a non-positive SECONDS calls THUNK
without a bound.

SBCL's deadline timer interrupts the calling thread, which is what reaches a
library write parked in `poll'; a port without that timer keeps the old
unbounded behavior rather than pretending to bound it."
  #+sbcl
  (if (and seconds (plusp seconds))
      (sb-sys:with-deadline (:seconds seconds) (funcall thunk))
      (funcall thunk))
  #-sbcl
  (progn
    (declare (ignore seconds))
    (funcall thunk)))

;;; ---------------------------------------------------------------------------
;;; The streaming read
;;; ---------------------------------------------------------------------------
;;;
;;; A caller that streams states `:ON-CHUNK', `:IDLE-TIMEOUT-SECONDS', or both.
;;; The body is then answered as it arrives instead of after it ends, which is
;;; what the two model protocols need: they carry server-sent events, a panel
;;; draws each one as it lands, and the provider's own bound (`streamIdleTimeoutMs',
;;; 300 s by default) is about the gap between chunks rather than the size of the
;;; answer.  A whole-exchange bound cannot express that: it interrupts an answer
;;; that is arriving slowly but steadily, which is the one shape a long generation
;;; has.
;;;
;;; The read runs on its own thread because nothing here can interrupt the
;;; library's blocking read; the caller consumes what that thread posts, and the
;;; wait for each message is the bound.  Closing the response is how a caller that
;;; gives up unblocks the reader, which is why the stream itself crosses the
;;; boundary in a cell the reader publishes before its first chunk.

(defconstant +stream-chunk-octets+ 8192
  "How many octets one incremental read asks the library for.

A read answers what the socket has rather than waiting for a full buffer, so this
is a ceiling on one message between the reader and the caller, not a wait.")

(defstruct (stream-mailbox (:constructor %make-stream-mailbox))
  "One thread's messages to another, with a bounded wait.

The queue and its semaphore move together: a message is enqueued under the lock
before the semaphore is signalled, so a waiter that is woken always finds it."
  (lock (eikonal.harness.threads:make-mutex :name "dsh http stream mailbox"))
  (queue '())
  (semaphore (eikonal.harness.threads:make-semaphore :name "dsh http stream" :count 0)))

(defun %mailbox-post (mailbox message)
  "Append MESSAGE to MAILBOX and wake one waiter."
  (eikonal.harness.threads:with-mutex ((stream-mailbox-lock mailbox))
    (setf (stream-mailbox-queue mailbox)
          (nconc (stream-mailbox-queue mailbox) (list message))))
  (eikonal.harness.threads:signal-semaphore (stream-mailbox-semaphore mailbox))
  (values))

(defun %mailbox-take (mailbox seconds)
  "The oldest message in MAILBOX, or :TIMED-OUT after SECONDS (NIL waits forever)."
  (if (eikonal.harness.threads:wait-on-semaphore (stream-mailbox-semaphore mailbox) :timeout seconds)
      (eikonal.harness.threads:with-mutex ((stream-mailbox-lock mailbox))
        (pop (stream-mailbox-queue mailbox)))
      :timed-out))

(defstruct (utf8-chunk-decoder (:constructor make-utf8-chunk-decoder))
  "A UTF-8 decoder that spans chunk boundaries.

The seam answers text and a socket boundary is arbitrary, so one character can be
split between two reads.  The octets of an incomplete trailing sequence are held
here until the rest of it arrives, which is what a stream decoder does and what
decoding each read on its own gets wrong: `util/json' would then read a
replacement character where the provider sent one CJK codepoint."
  (pending (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))

(defun %utf8-sequence-length (octet)
  "How many octets the UTF-8 sequence starting at OCTET takes.
A continuation octet and an over-long lead are answered 1: neither can start a
sequence, so one octet goes to the decoder, which replaces it."
  (cond ((< octet #x80) 1)
        ((< octet #xe0) 2)
        ((< octet #xf0) 3)
        ((< octet #xf8) 4)
        (t 1)))

(defun %utf8-incomplete-tail (octets)
  "How many trailing octets of OCTETS are a sequence that is still incomplete.

Four octets are looked at, which is the longest a UTF-8 sequence can be; a byte
in front of the last run that is not a continuation octet is the start of that
sequence, and the run stays incomplete while fewer octets follow it than the
sequence takes.  A run with no lead octet in front of it can never be completed,
so nothing is held back for it."
  (let ((length (length octets)))
    (block tail
      (loop for back from 1 to (min 4 length)
            for octet = (aref octets (- length back))
            do (unless (<= #x80 octet #xbf)
                 (return-from tail
                   (if (< back (%utf8-sequence-length octet)) back 0))))
      0)))

(defun utf8-chunk-text (decoder octets)
  "OCTETS as text, decoded with DECODER's held-back octets, keeping a torn tail.

The answer may be empty when OCTETS is only the start of a character, which is why
the caller tests the length before it calls a chunk callback."
  (let* ((pending (utf8-chunk-decoder-pending decoder))
         (held (length pending))
         (buffer (make-array (+ held (length octets))
                             :element-type '(unsigned-byte 8))))
    (replace buffer pending)
    (replace buffer octets :start1 held)
    (let* ((tail (%utf8-incomplete-tail buffer))
           (complete (- (length buffer) tail)))
      (setf (fill-pointer pending) 0)
      (loop for index from complete below (length buffer)
            do (vector-push-extend (aref buffer index) pending))
      (if (zerop complete)
          ""
          (%response-text (subseq buffer 0 complete))))))

(defun %input-ready-predicate (stream)
  "A predicate answering whether STREAM has an octet already buffered.

The read below batches what has already arrived, so it asks this between octets and
never waits in it.  The stream it asks is whatever the library returned for the
body, and a body the library keeps alive is wrapped: neither wrapper implements
LISTEN, so asking one signals `no applicable method for SB-GRAY:STREAM-LISTEN' —
which is how a streamed turn failed in production while its answer was arriving.
The predicate is therefore built from what the stream is, and it closes over the
stream it was built for:

  * a file-descriptor stream — the socket itself — answers LISTEN without blocking;
  * a chunked stream answers its own buffered-chunk test rather than CHUNGA's
    LISTEN, which blocks to refill the chunk; that is what keeps a piece from
    waiting for a whole buffer before the caller sees it;
  * a kept-alive wrapper is transparent: it answers for the stream it wraps, which
    is why the predicate and not the caller must carry that stream — asking the
    wrapper with the stream beneath it is the same failure in a new place;
  * any other stream that implements the gray LISTEN protocol (the TLS stream is
    one) is asked through LISTEN;
  * anything else answers NIL, which costs that response its batching — a piece per
    octet — and nothing else."
  (typecase stream
    (sb-sys:fd-stream (lambda () (listen stream)))
    (dexador.keep-alive-stream:keep-alive-chunked-stream
     (let ((chunked (dexador.keep-alive-stream::chunga-stream stream)))
       (lambda () (chunga::chunked-input-available-p chunked))))
    (dexador.keep-alive-stream:keep-alive-stream
     (let ((inner (dexador.keep-alive-stream:keep-alive-stream-stream stream)))
       (if inner (%input-ready-predicate inner) (constantly nil))))
    (chunga:chunked-input-stream
     (lambda () (chunga::chunked-input-available-p stream)))
    (t (if (compute-applicable-methods #'sb-gray:stream-listen (list stream))
           (lambda () (listen stream))
           (constantly nil)))))

(defun %stream-read (mailbox cell url method headers content idle-seconds start-seconds)
  "Read one response into MAILBOX as :STATUS, :CHUNK, :IDLE, :END and :FAILED messages.

A 4xx or 5xx is a response here like any other — the status and headers are what
the caller classifies, and its body is read the same way — which is the seam's
contract.  Anything else the reader meets travels as a `:FAILED' message, so the
condition is signalled on the caller's thread rather than the reader's.

START-SECONDS bounds the phase before the response head — writing the request
body and waiting for the status line and headers — because the library bounds a
connect and each read but not that write.  The body read is outside that bound
and uses IDLE-SECONDS, so a read that goes silent wakes here rather than in the
library's default ten seconds — that default is shorter than a model's thinking
pause, and the provider's own bound is the one that applies.  A wake-up for that
reason is a `:IDLE' message, which is what lets the caller classify silence as
the provider's idle timeout instead of a transport failure."
  (labels ((read-body (stream)
           ;; A read error has to reach the caller as this request's failure.  Left to
           ;; escape, it kills the reader thread with nothing posted, and the caller
           ;; then waits out its whole idle bound — a silent stall instead of an error.
           (handler-case (drain stream)
             (sb-sys:io-timeout () (%mailbox-post mailbox '(:idle)))
             (error (condition) (%mailbox-post mailbox (list :failed condition)))))
         (drain (stream)
           ;; READ-BYTE rather than READ-SEQUENCE: the latter fills its buffer
           ;; before answering, so a body would arrive in one piece at the end —
           ;; which is exactly what a panel drawing a stream cannot use.  One
           ;; octet blocks until the stream has something, and the readiness
           ;; predicate then takes whatever else is already buffered, so a message
           ;; is prompt and rarely one octet long.
           (let ((ready-p (%input-ready-predicate stream)))
             (unwind-protect
                  (let ((buffer (make-array +stream-chunk-octets+
                                            :element-type '(unsigned-byte 8))))
                    (loop
                      (let ((first (read-byte stream nil nil)))
                        (when (null first) (return))
                        (setf (aref buffer 0) first)
                        (let ((filled 1))
                          (loop while (and (< filled (length buffer))
                                           (funcall ready-p))
                                do (let ((next (read-byte stream nil nil)))
                                     (if (null next)
                                         (return)
                                         (progn (setf (aref buffer filled) next)
                                                (incf filled)))))
                          (%mailbox-post mailbox
                                         (list :chunk (subseq buffer 0 filled)))))))
               (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil))))))
    (%discard-pooled-connections)
    (handler-case
        (multiple-value-bind (stream status response-headers)
            (%call-with-start-deadline
             start-seconds
             (lambda ()
               (dex:request url
                            :method method
                            :headers headers
                            :content content
                            :max-redirects 0
                            :force-binary t
                            :want-stream t
                            :read-timeout idle-seconds)))
          (setf (first cell) stream)
          (%mailbox-post mailbox (list :status status (%response-headers response-headers)))
          (read-body stream))
      (sb-sys:deadline-timeout ()
        ;; The request had not reached a response head.  This is the phase the
        ;; provider's idle bound does not cover, so it gets its own condition
        ;; instead of being reported as a stream that went silent.
        (%mailbox-post mailbox
                       (list :failed
                             (make-condition 'http-stream-start-timeout-error
                                             :seconds start-seconds))))
      (dex:http-request-failed (condition)
        ;; The library raises this for every status from 400 up, and for a status
        ;; of 0.  Its body is a stream here, so it is read like a success body.
        (let ((stream (dex:response-body condition)))
          (setf (first cell) (and (streamp stream) stream))
          (%mailbox-post mailbox (list :status (dex:response-status condition)
                                       (%response-headers (dex:response-headers condition))))
          (if (streamp stream)
              (read-body stream)
              (%mailbox-post mailbox (list :chunk (%response-text stream))))))
      (error (condition) (%mailbox-post mailbox (list :failed condition)))))
  (%mailbox-post mailbox '(:end)))

(defun %stream-collect (mailbox cell reader on-chunk idle-seconds
                        &key on-response signal)
  "Consume MAILBOX into the seam's response plist, answering the body as text.

ON-RESPONSE, when given, is called with the status and headers as soon as the
response begins, before any body piece: a caller that streams has to know whether
the answer is a success before it can decide what the pieces mean — a rejection's
body is a document about the failure, not a stream of events.  Upstream's `fetch'
gives a response head before its body for the same reason.

SIGNAL, when given, is the caller's cancellation signal (B2).  It is checked
before every mailbox wake-up, so a silent stream is noticed as well as one that
keeps sending; on abort the response stream is closed to unblock the reader and
HTTP-REQUEST-ABORTED-ERROR is signalled instead of a timeout.

Every message resets the bound, so the wait is per message and never over the
whole exchange: that is what makes a long answer that keeps arriving survive, and
a silent one fail.  When the caller stated no idle bound, `*REQUEST-DEADLINE-SECONDS*'
is what one message may take, which is the shape that bound had before there was
a streaming read; a NIL there waits without a bound."
  (let ((decoder (make-utf8-chunk-decoder))
        (pieces '())
        (status nil)
        (headers nil))
    (labels ((stop-reader ()
               ;; Closing the response is what unblocks a reader sitting in a
               ;; read; the join is a short handoff, not a wait.
               (let ((stream (first cell)))
                 (when stream (handler-case (progn (close stream)) (error (condition) (declare (ignore condition)) nil))))
               (eikonal.harness.threads:join-thread reader :timeout 0.05 :default nil))
             (give-up ()
               (stop-reader)
               (if idle-seconds
                   (error 'http-stream-idle-timeout-error :seconds idle-seconds)
                   (error 'http-request-timeout-error
                          :seconds *request-deadline-seconds*)))
             (abort-request ()
               (stop-reader)
               (error 'http-request-aborted-error
                      :reason (and signal (abort-signal-reason signal)))))
      (let ((last (get-internal-real-time)))
        (loop
          (when (and signal (abort-signal-aborted-p signal))
            (abort-request))
          (let* ((limit (or idle-seconds *request-deadline-seconds*))
                 (spent (/ (- (get-internal-real-time) last)
                           internal-time-units-per-second))
                 (slice (if limit
                            (min 0.1 (max 0.001 (- limit spent)))
                            0.1))
                 (message (%mailbox-take mailbox slice)))
            (cond
              ((eq message :timed-out)
               (when (and limit (>= (+ spent slice) limit))
                 (give-up)))
              (t
               (setf last (get-internal-real-time))
               (case (car message)
                 (:status (setf status (second message)
                                headers (third message))
                          (when on-response (funcall on-response status headers)))
                 (:chunk (let ((piece (utf8-chunk-text decoder (second message))))
                           (when (plusp (length piece))
                             (when on-chunk (funcall on-chunk piece))
                             (push piece pieces))))
                 (:idle (if idle-seconds
                            (error 'http-stream-idle-timeout-error :seconds idle-seconds)
                            (error 'http-request-timeout-error
                                   :seconds *request-deadline-seconds*)))
                 (:end (return))
                 (:failed (error (second message)))))))))
      ;; The reader has posted its last message, so this is a handoff rather than
      ;; a wait; the bound is there because a close it is still inside may not
      ;; have returned yet.
      (eikonal.harness.threads:join-thread reader :timeout 1 :default nil)
      (list :status status :headers headers
            :body (apply #'concatenate 'string (nreverse pieces))))))

(defun %streaming-request (request headers on-chunk idle-seconds &key on-response signal)
  "One exchange whose body is read as it arrives.

The library's own defaults are captured here, on the caller's thread, and rebound
on the reader's: a thread does not inherit dynamic bindings, and a caller's
`(let ((dexador:*default-proxy* nil)) …)' — which the loopback mock server and any
proxy-aware deployment rely on — must reach the request it wraps.  This is the
same capture `%CALL-WITH-DEADLINE' makes, and for the same reason.

START-SECONDS is the request's `:RESPONSE-START-TIMEOUT-SECONDS' when it states
one, otherwise `*STREAM-RESPONSE-START-TIMEOUT-SECONDS*'.  It bounds only the
phase before the response head; the body read is governed by IDLE-SECONDS."
  (let* ((mailbox (%make-stream-mailbox))
         (cell (list nil))
         (proxy dexador:*default-proxy*)
         (read-timeout dexador:*default-read-timeout*)
         (connect-timeout dexador:*default-connect-timeout*)
         (not-verify-ssl dexador:*not-verify-ssl*)
         (verbose dexador:*verbose*)
         (url (getf request :url))
         (method (or (getf request :method) :get))
         (content (%request-content (getf request :body)))
         (start-seconds (or (getf request :response-start-timeout-seconds)
                            *stream-response-start-timeout-seconds*))
         (reader (eikonal.harness.threads:make-thread
                  (lambda ()
                    (let ((dexador:*default-proxy* proxy)
                          (dexador:*default-read-timeout* read-timeout)
                          (dexador:*default-connect-timeout* connect-timeout)
                          (dexador:*not-verify-ssl* not-verify-ssl)
                          (dexador:*verbose* verbose))
                      (%stream-read mailbox cell url method headers content
                                    (or idle-seconds *request-deadline-seconds*)
                                    start-seconds)))
                  :name "dsh http stream")))
    (%stream-collect mailbox cell reader on-chunk idle-seconds
                     :on-response on-response :signal signal)))

(defun http-request (request)
  "Answer REQUEST as the seam's response plist.

This function is the transport, and it is what a host passes as a `:fetch'.  See
the file header for the shape of REQUEST and of the answer.

The body is read in one of three ways, and REQUEST says which:

  `:MAX-BYTES'             the bounded whole read: a declared or observed length
                           over the bound is refused, and the caller holds text;
  `:ON-CHUNK' and/or
  `:IDLE-TIMEOUT-SECONDS'
  and/or `:ON-RESPONSE'    the streaming read: the body is answered as it arrives,
                           `:ON-RESPONSE' sees the status and headers before the
                           first piece, `:ON-CHUNK' sees each decoded piece, and
                           the idle bound is the silence between pieces rather than
                           the exchange, so an answer that keeps arriving is never
                           interrupted for taking long;
  neither                  the whole body, bounded as one exchange by
                           `*REQUEST-DEADLINE-SECONDS*'.

`:MAX-BYTES' wins when a request states it together with a streaming key: capping
is for a body the caller will hold whole, and the two are different shapes."
  (let ((headers (%header-alist (getf request :headers)))
        (max-bytes (getf request :max-bytes))
        (on-chunk (getf request :on-chunk))
        (on-response (getf request :on-response))
        (idle-seconds (getf request :idle-timeout-seconds))
        (signal (getf request :signal)))
    ;; B2: a request whose caller already cancelled never opens a socket.
    (when (and signal (abort-signal-aborted-p signal))
      (error 'http-request-aborted-error
             :reason (abort-signal-reason signal)))
    (cond
      (max-bytes
       ;; The capped read gets a signal that is also aborted when this request's
       ;; whole-body deadline expires, so a timed-out reader thread can end (B2).
       (let* ((internal (eikonal.harness.util.timeout:make-abort-signal))
              (request-signal
                (if signal
                    (eikonal.harness.util.timeout:fuse-abort-signals
                     (list signal internal))
                    internal)))
         (%call-with-deadline
          *request-deadline-seconds*
          (lambda ()
            (%capped-response (getf request :url) (getf request :method) headers
                              (%request-content (getf request :body)) max-bytes
                              :signal request-signal))
          :on-timeout
          (lambda ()
            (eikonal.harness.util.timeout:abort-signal-abort
             internal (list :kind :timeout))))))
      ((or on-chunk idle-seconds on-response)
       (%streaming-request request headers on-chunk idle-seconds
                           :on-response on-response :signal signal))
      (t
       (%call-with-deadline
        *request-deadline-seconds*
        (lambda ()
          (%discard-pooled-connections)
          (handler-case
              (multiple-value-bind (payload status response-headers)
                  (dex:request (getf request :url)
                               :method (or (getf request :method) :get)
                               :headers headers
                               :content (%request-content (getf request :body))
                               :max-redirects 0
                               :force-binary t)
                (list :status status
                      :headers (%response-headers response-headers)
                      :body (%response-text payload)))
            (dex:http-request-failed (condition)
              ;; The library raises this for every status from 400 up, and for a
              ;; status of 0, which is a reply too broken to have one.  Both are
              ;; answers the caller classifies, so both become a response plist.
              (list :status (dex:response-status condition)
                    :headers (%response-headers (dex:response-headers condition))
                    :body (%response-text (dex:response-body condition)))))))))))
