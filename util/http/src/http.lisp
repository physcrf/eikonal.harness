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
;;;; Three decisions are worth recording, because each one is a place a reader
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
;;;; The body is decoded here, not by the library
;;;;   The library decodes according to the charset the provider declares and
;;;;   falls back to octets when it cannot.  This port decodes as UTF-8 with
;;;;   errors suppressed, which is the one behavior the seam asks for: a
;;;;   response cut mid-character at the end is the host's to resolve, and the
;;;;   reply to a stream that died is its events and not a decoding failure.
;;;;
;;;; The one timeout is the transport's own
;;;;   There is still no cancellation: nothing here can interrupt a blocking write,
;;;;   so the bound is on how long the `http-request' caller waits (the call runs
;;;;   on its own thread) rather than on the call itself.  Without it a request
;;;;   whose peer stops reading hangs forever — the library bounds a connect and
;;;;   each read but NOT the request-body write, and that is the stall observed in
;;;;   production (a turn that never produced anything while the body write sat in
;;;;   `poll').  `streamIdleTimeoutMs' stays validated and unread: it configures
;;;;   the adapter, and a utility may not depend on one, so the same default lives
;;;;   here as `*REQUEST-DEADLINE-SECONDS*'.
;;;;
;;;; The library is dexador, which is this ecosystem's HTTP client and already
;;;; carries the TLS, the compression and the chunked framing that a
;;;; hand-written socket would put in this file.  A body that arrives compressed
;;;; is decompressed before the binary request is answered — the library
;;;; decompresses on the `content-encoding' header, which it reads before it
;;;; decides whether to decode text — so what reaches the SSE framer is always
;;;; the text the provider meant to send, whether or not this system negotiated
;;;; the encoding.

(in-package #:dsh.util.http)

(defparameter *request-deadline-seconds* 300
  "How long one HTTP request may take before the transport gives up on it.

The library bounds a connect and each read, but not the write of the request body,
so a socket whose peer stops reading blocks the body write forever.  This bound is
the transport's own, applied to the whole exchange; it matches the provider row's
`streamIdleTimeoutMs' default (300 s) and its intent, and it is a `DEFPARAMETER'
rather than a per-call argument because the seam's `:fetch' is a function of one
request plist.  A host that wants another value binds or `SETF's it.  NIL disables
the bound, which is the pre-existing behavior and what a caller that wants to wait
indefinitely asks for.")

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

(defun %read-at-most (stream limit)
  "At most LIMIT octets from STREAM, as a fresh vector.

Reading stops at LIMIT instead of draining the rest: the caller is bounding what
one response may cost, and the remainder belongs to a body it is about to refuse."
  (let ((buffer (make-array limit :element-type '(unsigned-byte 8)))
        (filled 0))
    (loop while (< filled limit)
          do (let ((next (read-sequence buffer stream :start filled)))
               (when (= next filled) (return))
               (setf filled next)))
    (subseq buffer 0 filled)))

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

(defun %capped-response (url method headers content max-bytes)
  "One request whose body is read at most MAX-BYTES plus one octet.

A declared `Content-Length' over the bound is refused before the body is read at
all, which is the original's `readCapped' shape; otherwise the extra octet is what
tells the caller its answer was cut, since the seam's own cap check then sees a body
one byte over.  Either way the transport never holds more than the bound.

Both arms refuse a live body the read had to cut: a status the library reports as
failed is no reason to take in a document that overran the bound, and the caller's
same condition then covers both shapes."
  (handler-case
      (multiple-value-bind (stream status response-headers)
          (dex:request url
                       :method (or method :get)
                       :headers headers
                       :content content
                       :max-redirects 0
                       :force-binary t
                       :want-stream t)
        (unwind-protect
             (progn
               (let ((declared (%declared-length response-headers)))
                 (when (and declared (> declared max-bytes))
                   (error 'http-response-too-large-error
                          :max-bytes max-bytes :declared declared)))
               (list :status status
                     :headers (%response-headers response-headers)
                     :body (%response-text
                            (%refuse-over-cap (%read-at-most stream (1+ max-bytes))
                                              max-bytes))))
          (ignore-errors (close stream))))
    (dex:http-request-failed (condition)
      ;; The library raises this for every status from 400 up; its body is a stream
      ;; here, so it is read under the same bound and closed.
      (let ((stream (dex:response-body condition)))
        (unwind-protect
             (list :status (dex:response-status condition)
                   :headers (%response-headers (dex:response-headers condition))
                   :body (if (streamp stream)
                             (%response-text
                              (%refuse-over-cap (%read-at-most stream (1+ max-bytes))
                                                max-bytes))
                             (%response-text stream)))
          (when (streamp stream) (ignore-errors (close stream))))))))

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

(defun %call-with-deadline (seconds thunk)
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
              (sb-thread:join-thread
               (sb-thread:make-thread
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
           (error 'http-request-timeout-error :seconds seconds))
          ((and (consp outcome) (eq (car outcome) :failed))
           (error (cadr outcome)))
          (t (cadr outcome))))))

(defun http-request (request)
  "Answer REQUEST as the seam's response plist.

This function is the transport, and it is what a host passes as a `:fetch'.  See
the file header for the shape of REQUEST and of the answer; the wait is bounded by
`*REQUEST-DEADLINE-SECONDS*'.

A caller that states `:MAX-BYTES' gets a bounded read: a declared overrun is
refused before the body is read, and anything else is read at most one octet past
the bound, so the seam's own cap check still sees the truncation."
  (let ((headers (%header-alist (getf request :headers)))
        (max-bytes (getf request :max-bytes)))
    (%call-with-deadline
     *request-deadline-seconds*
     (lambda ()
       (if max-bytes
           (%capped-response (getf request :url) (getf request :method) headers
                             (%request-content (getf request :body)) max-bytes)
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
                     :body (%response-text (dex:response-body condition))))))))))
