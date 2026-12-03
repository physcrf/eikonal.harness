;;;; errors.lisp --- the conditions the transport signals
;;;;
;;;; One family, in the shape the rest of this port uses: a base class carrying
;;;; a `code' the reader exposes, and a subclass per rule.
;;;;
;;;; HTTP-ERROR is the base, and it is also the answer to "what does a failure
;;;; of this system look like".  A request that cannot be refused in advance —
;;;; a host that is not listening, a TLS handshake that fails — is left to the
;;;; library that meets it, because the library names the failure more precisely
;;;; than a wrapper around it would (this is the same choice `eikonal.harness.spill' makes
;;;; for a full disk).  What is refused here is the one thing the transport can
;;;; see before a socket exists: a header that would split the request.

(in-package #:eikonal.harness.util.http)

(define-condition http-error (error)
  ((code :initarg :code
         :initform "HTTP_ERROR"
         :reader http-error-code))
  (:documentation
   "The base of every condition the HTTP transport signals.")
  (:report (lambda (condition stream)
             (format stream "The HTTP transport failed (~a)."
                     (http-error-code condition)))))

(define-condition http-invalid-header-error (http-error)
  ((name :initarg :name
         :initform nil
         :reader http-invalid-header-error-name))
  (:default-initargs :code "HTTP_INVALID_HEADER")
  (:documentation
   "A request header carries a character that would split the request.

The seam hands the transport an authorization header built from a credential
the host read from an environment variable or a settings file, so the value is
input from outside this port.  A carriage return or a line feed in it would end
the header and let what follows be read as another one, which is the request
smuggling the platform's `fetch' refuses with a TypeError.  A null is refused
with them because it truncates the line in some servers.")
  (:report (lambda (condition stream)
             (format stream
                     "The request header ~s carries a carriage return, a line feed, or a null, which a header name and value may not hold."
                     (http-invalid-header-error-name condition)))))

(define-condition http-request-timeout-error (http-error)
  ((seconds :initarg :seconds
            :initform nil
            :reader http-request-timeout-error-seconds))
  (:default-initargs :code "HTTP_REQUEST_TIMEOUT")
  (:documentation
   "A request outlived the transport's own bound without answering.

The library bounds a connect and each read, but not the write of the request body:
a socket whose peer stops reading makes the body write block in `poll' with no
timeout, so the request — and the turn waiting on it — would otherwise hang
forever.  The seconds the bound allowed are carried so the report says how long
the transport waited.")
  (:report (lambda (condition stream)
             (format stream
                     "The HTTP request did not finish within ~a second~:p; the transport gave up on it (a connect or a read has its own bound, but a stalled request-body write has none in the library)."
                     (http-request-timeout-error-seconds condition)))))

(define-condition http-stream-start-timeout-error (http-request-timeout-error)
  ()
  (:default-initargs :code "HTTP_STREAM_START_TIMEOUT")
  (:documentation
   "A streaming request did not receive its response head within the start bound.

The provider's idle bound measures silence between pieces of a response that has
started; this one measures the earlier phase — writing the request body and
waiting for the status and headers.  The library bounds a connect and each read
but not the request-body write, so a socket whose peer stops reading parks that
write in `poll'; without this condition the caller would wait out the whole idle
bound and report a stream that never existed.")
  (:report (lambda (condition stream)
             (format stream
                     "The streaming request did not receive its response head within ~a second~:p; the transport gave up before the response started."
                     (http-request-timeout-error-seconds condition)))))

(define-condition http-stream-idle-timeout-error (http-error)
  ((seconds :initarg :seconds
            :initform nil
            :reader http-stream-idle-timeout-error-seconds))
  (:default-initargs :code "HTTP_STREAM_IDLE_TIMEOUT")
  (:documentation
   "A streaming response sent nothing for longer than the caller's idle bound.

This is the bound the provider configures (`streamIdleTimeoutMs', 300 s by
default), and the one HTTP-REQUEST-TIMEOUT-ERROR is not: it is reset by every
chunk that arrives, so an answer that keeps sending is never interrupted for
taking long overall, and one that goes silent is refused once the bound is spent.
The seconds the bound allowed are carried so the report says how long the
transport listened before giving up.")
  (:report (lambda (condition stream)
             (format stream
                     "The response sent no data for ~a second~:p; the transport gave up on the stream (the idle bound, which every arriving chunk resets, rather than the whole-exchange one)."
                     (http-stream-idle-timeout-error-seconds condition)))))

(define-condition http-request-aborted-error (http-error)
  ((reason :initarg :reason
           :initform nil
           :reader http-request-aborted-error-reason))
  (:default-initargs :code "HTTP_REQUEST_ABORTED")
  (:documentation
   "The caller's cancellation signal aborted while the request was in flight.

B2: the request plist may carry `:SIGNAL'.  A streaming read checks it between
pieces — and between mailbox wake-ups, so a silent stream notices too — closes
the response stream to unblock the reader, and signals this condition instead of
a timeout.  The agent loop sees its abort signal already aborted and classifies
the turn as `:aborted`, not as a retryable transport failure.")
  (:report (lambda (condition stream)
             (format stream
                     "The HTTP request was aborted by its caller~@[ (~a)~]."
                     (http-request-aborted-error-reason condition)))))

(define-condition http-response-too-large-error (http-error)
  ((max-bytes :initarg :max-bytes
              :initform nil
              :reader http-response-too-large-error-max-bytes)
   (declared :initarg :declared
             :initform nil
             :reader http-response-too-large-error-declared))
  (:default-initargs :code "HTTP_RESPONSE_TOO_LARGE")
  (:documentation
   "A response the caller bounded exceeded the bound it stated.

DECLARED is the provider's own `Content-Length' when it stated one, which is what
lets a caller refuse an oversized answer before its body is read at all; the bound
itself is carried so the report names it.")
  (:report (lambda (condition stream)
             (format stream
                     "The response exceeds the maximum of ~a bytes~@[ (content-length ~a)~]."
                     (http-response-too-large-error-max-bytes condition)
                     (http-response-too-large-error-declared condition)))))
