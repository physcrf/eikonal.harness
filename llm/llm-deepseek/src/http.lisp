;;;; http.lisp --- the transport seam
;;;;
;;;; The original calls the platform's `fetch` directly, at three places: the
;;;; chat-completions request, the Messages request, and every Files API
;;;; operation.  A Common Lisp port has no such global, so the transport is a
;;;; value the host supplies — a function of one request plist answering a
;;;; response plist.  NO-HTTP-TRANSPORT is the default, and it refuses rather
;;;; than pretending, the way the spill backends refuse an unimplemented save.
;;;;
;;;;   request   (:url "https://…" :method :post
;;;;              :headers ("authorization" "Bearer …" …)
;;;;              :body #(123 …))
;;;;   response  (:status 200 :headers ("content-type" "text/event-stream" …)
;;;;              :body "…")
;;;;
;;;; Two shapes are worth naming.
;;;;
;;;; The request body is octets, not text
;;;;   A JSON body and a multipart body travel the same way, and the multipart
;;;;   one carries image bytes.  A Common Lisp string cannot hold an arbitrary
;;;;   byte, so bytes are the only body shape that serves both, and the host
;;;;   sends them as they stand.
;;;;
;;;; The response body is text
;;;;   Every response this port reads is JSON or SSE, both of which are text in
;;;;   a known encoding.  Decoding it is the host's business, because the host
;;;;   is the one holding the socket; `TextDecoderStream` did the same work
;;;;   upstream, and a truncated multi-byte sequence at the end of a response is
;;;;   the host's to resolve.
;;;;
;;;; Upstream's `redirect: 'error'` and its `AbortSignal` have no counterpart
;;;; here.  The first is a fetch option this seam does not model, so a host that
;;;; follows redirects has to refuse them itself before credentials can leave the
;;;; origin; the second belongs to a cancellation model this port does not have,
;;;; which is the same absence recorded for the streaming adapters.

(in-package #:dsh.llm.llm-deepseek)

(defun no-http-transport (request)
  "Refuse REQUEST, there being no transport installed.

The default value of every `:fetch` in this package, so a host that forgets to
supply one is told which value is missing rather than reading a failed
connection."
  (declare (ignore request))
  (error "llm-deepseek: no HTTP transport is installed; supply a :FETCH function"))

(defun http-response-status (response)
  "The HTTP status RESPONSE reports."
  (getf response :status))

(defun http-response-body (response)
  "The decoded body text RESPONSE carries."
  (getf response :body))

(defun http-response-ok-p (response)
  "Whether RESPONSE reports a successful status.

The original asks `response.ok`, which is true for every status from 200 through
299 and false for everything else."
  (let ((status (http-response-status response)))
    (and (integerp status) (<= 200 status 299))))

(defun http-header-value (headers name)
  "The value of header NAME in HEADERS, or NIL when it carries none.

HEADERS is the plist a request or a response carries, so this is the reader for
one header of either.  Names are matched without regard to case, which is what
`Headers.get` does and what HTTP requires: a gateway may spell `Retry-After`
where the original writes `retry-after`, and the two name one header."
  (loop for (key value) on headers by #'cddr
        when (and (stringp key) (string-equal key name)) return value))

(defun http-response-header (response name)
  "The value of header NAME in RESPONSE, or NIL when it carries none."
  (http-header-value (getf response :headers) name))
