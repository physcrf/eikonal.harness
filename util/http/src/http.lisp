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
;;;; What is absent is absent for the reason the seam records: there is no
;;;; cancellation and no timeout, both being the asynchrony this port does not
;;;; have.  A `streamIdleTimeoutMs' a provider row configures is therefore
;;;; validated and unread, and a request that hangs hangs.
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

(defun http-request (request)
  "Answer REQUEST as the seam's response plist.

This function is the transport, and it is what a host passes as a `:fetch'.  See
the file header for the shape of REQUEST and of the answer."
  (let ((headers (%header-alist (getf request :headers))))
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
              :body (%response-text (dex:response-body condition)))))))
