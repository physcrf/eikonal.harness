;;;; provider.lisp --- the anonymous public HTTP(S) fetch provider
;;;;
;;;; Port of `packages/web/web-fetch-http/src/provider.ts'.  Safe retrieval for
;;;; `ctx.web': validate the URL, fetch, classify the content type, and cap the
;;;; decoded body.  A non-2xx response is a result, not an error.
;;;;
;;;; 0.2.1-rc.3 removed the address pre-check: the provider no longer resolves a
;;;; hostname to refuse loopback, private, link-local, or reserved destinations.
;;;; A deployment that must keep the model away from them restricts the process's
;;;; network access or adds a `tools/pre-execute' policy.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The transport is the `:fetch' option
;;;;     `publicHttpNetwork.request' and `requestVia' hand a URL and a dispatcher
;;;;     to `undici'.  There is no dispatcher here, so the request is one call to
;;;;     the `:fetch' option — a function of one request plist answering one
;;;;     response plist, defaulting to EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST — which is the
;;;;     seam the search provider established.  The request carries the URL, the
;;;;     method, and the two headers; the response carries a status, a header
;;;;     plist, and an already-decoded body string.
;;;;   A redirect is refused, not followed
;;;;     The original follows same-origin hops up to `maxRedirects' and refuses a
;;;;     cross-origin or over-budget one.  The transport chosen here does not
;;;;     follow redirects — EIKONAL.HARNESS.UTIL.HTTP sets MAX-REDIRECTS to zero and answers
;;;;     the 3xx — and the provider has no dispatcher of its own to re-issue a
;;;;     hop, so every redirect status reaching this layer is refused with
;;;;     `WEB_REDIRECT_BLOCKED'.  `maxRedirects' is therefore validated but
;;;;     unread, which the service header records.
;;;;   There is no byte stream, so the caps are applied to the decoded body
;;;;     The original rejects a declared `Content-Length' over the byte cap,
;;;;     cuts a growing stream at the cap, and truncates the decoded text to the
;;;;     character cap.  The transport hands over a complete string, so the
;;;;     declared length is still checked first, but the byte cap is applied to
;;;;     the string's UTF-8 size on the way out (cutting at a character boundary)
;;;;     rather than by aborting a read.  The observable result for a body the
;;;;     server under-reports is the same truncated value.
;;;;   The declared charset is validated, but the transport decoded the body
;;;;     The original resolves a `TextDecoder' from the declared charset and
;;;;     decodes the bytes with it.  The transport has already decoded as UTF-8,
;;;;     so CHARSET-ENCODING is called only to refuse an unrecognized label; the
;;;;     bytes are never re-decoded here.  A declared non-UTF-8 charset therefore
;;;;     cannot change the returned text, a deviation the transport seam forces.
;;;;   There is no deadline, so a timeout is unobservable
;;;;     `deadline(signal, timeoutMs, "WEB_FETCH_TIMEOUT")' arms a timer the
;;;;     transport race could honour.  The transport here cannot be interrupted,
;;;;     so `timeoutMs' is validated but unread and `WEB_FETCH_TIMEOUT' is never
;;;;     raised; a caller's own cancellation is still observed at the checkpoints
;;;;     and reported as `WEB_ABORTED'.

(in-package #:eikonal.harness.native.web-fetch-http)

(alexandria:define-constant +local-fetch-provider-id+ "http"
  :test #'equalp
  :documentation "Stable id this provider registers under.")

(alexandria:define-constant +accept+ "text/html,application/xhtml+xml,text/*;q=0.9,application/json;q=0.8"
  :test #'equalp
  :documentation "The `accept' header sent on every request.")

(alexandria:define-constant +redirect-statuses+ '(301 302 303 307 308)
  :test #'equalp
  :documentation "HTTP redirect status codes; the transport answers them and this layer refuses.")

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defclass http-fetch-provider (web-fetch-provider)
  ((options :initarg :options :reader %options))
  (:documentation
   "The anonymous HTTP(S) fetch provider.

An OPTIONS plist carries the limits and the `:fetch' transport.  A non-2xx
response is a result; a redirect is a provider error, because the transport does
not follow one."))

(defun make-http-fetch-provider (options)
  "Construct the provider over OPTIONS.

OPTIONS is `(:max-response-bytes :max-body-chars :timeout-ms :max-redirects
:user-agent :fetch)'.  `:fetch' has no upstream counterpart: it is the transport
seam the port needs where the original calls `undici'.  There is no
`:resolve-addresses' any more: the original removed the address pre-check in
0.2.1-rc.3, see WEB-FETCH-PROVIDER-FETCH."
  (make-instance 'http-fetch-provider
                 :id +local-fetch-provider-id+
                 :options options))

(defmethod web-fetch-provider-available-p ((provider http-fetch-provider))
  "An anonymous public fetcher has no credentials to check, so it is always usable."
  (declare (ignore provider))
  t)

(defun %check-fetch-aborted (signal)
  "Signal WEB-ERROR `WEB_ABORTED' when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'web-error
           :message "web fetch aborted"
           :code "WEB_ABORTED"
           :cause (abort-signal-reason signal))))

(defun %header-value (headers name)
  "The value NAME holds in a response header plist, or NIL."
  (loop for (key value) on headers by #'cddr
        when (and (stringp key) (string-equal key name))
          return value))

(defun %truncate-to-bytes (text max-bytes)
  "TEXT cut to at most MAX-BYTES UTF-8 octets, at a character boundary."
  (let ((total 0) (end 0))
    (loop for index from 0 below (length text)
          for size = (string-size-in-octets (string (char text index)))
          do (if (> (+ total size) max-bytes)
                 (return)
                 (progn (incf total size) (setf end (1+ index)))))
    (subseq text 0 end)))

(defun %read-body (options response href)
  "Classify, cap, and decode the body of RESPONSE into a fetch result."
  (let* ((headers (getf response :headers))
         (content-type (%header-value headers "content-type"))
         (kind (classify-content-type content-type)))
    (unless kind
      (error 'web-error
             :message (format nil "unsupported content type ~s" (or content-type "unknown"))
             :code "WEB_UNSUPPORTED_CONTENT_TYPE"))
    ;; Resolve the declared charset before reading, so an unrecognized label
    ;; fails without accepting the body.  The decode itself already happened in
    ;; the transport, so only its validity is the provider's to check.
    (charset-encoding (parse-charset content-type))
    (let ((max-bytes (getf options :max-response-bytes))
          (max-chars (getf options :max-body-chars))
          (declared (%header-value headers "content-length")))
      (when declared
        (let ((length (parse-integer declared :junk-allowed t)))
          (when (and length (> length max-bytes))
            (error 'web-error
                   :message (format nil "response exceeds the maximum of ~d bytes" max-bytes)
                   :code "WEB_FETCH_TOO_LARGE"))))
      (let* ((content (or (getf response :body) ""))
             (byte-size (string-size-in-octets content))
             (byte-truncated (> byte-size max-bytes))
             (text (if byte-truncated (%truncate-to-bytes content max-bytes) content))
             (char-truncated (> (length text) max-chars))
             (text (if char-truncated (subseq text 0 max-chars) text)))
        (make-web-fetch-result
         :url href
         :status-code (getf response :status)
         :body (if (eq kind :html)
                   (make-web-fetch-html text)
                   (make-web-fetch-text text))
         :truncated (or byte-truncated char-truncated))))))

(defmethod web-fetch-provider-fetch ((provider http-fetch-provider) request &optional signal)
  "Retrieve REQUEST through the provider's transport."
  (%check-fetch-aborted signal)
  (let* ((options (%options provider))
         (url (validate-fetch-url (web-fetch-request-url request))))
    (%check-fetch-aborted signal)
    ;; A literal-only address check: no DNS (a fake-IP proxy resolves to
    ;; non-public addresses by design), but the SSRF spellings a model can
    ;; type directly -- loopback, RFC1918, link-local, metadata -- are
    ;; refused before the transport sees the URL.  The approval gate is the
    ;; primary boundary; this is the half that needs no resolver.
    (when (and (getf options :block-private-addresses t)
               (non-public-destination-p (fetch-url-hostname url)))
      (error 'web-error
             :message (format nil "refusing a non-public destination: ~a"
                              (fetch-url-hostname url))
             :code "WEB_BLOCKED_ADDRESS"))
    (%check-fetch-aborted signal)
    (let ((response
            (handler-case
                (funcall (or (getf options :fetch) #'http-request)
                         (list :url (fetch-url-href url)
                               :method :get
                               ;; The bound goes to the transport, not only to the
                               ;; checks below: an answer the model's URL made huge
                               ;; is then never held in memory, which is the
                               ;; original's `readCapped' shape.
                               :max-bytes (getf options :max-response-bytes)
                               :headers (list "user-agent" (getf options :user-agent)
                                              "accept" +accept+)))
              (web-error (condition)
                (error condition))
              (eikonal.harness.util.http:http-response-too-large-error (condition)
                ;; The bounded read refused the answer before taking it in, which the
                ;; seam reports with the same code a declared overrun gets.
                (error 'web-error
                       :message (format nil "response exceeds the maximum of ~d bytes"
                                        (getf options :max-response-bytes))
                       :code "WEB_FETCH_TOO_LARGE"
                       :cause condition))
              (error (condition)
                ;; The original's abort check inside the fetch catch: an in-flight
                ;; cancellation is not a transport failure.
                (%check-fetch-aborted signal)
                (error 'web-error
                       :message (format nil "web fetch failed: ~a" condition)
                       :code "WEB_PROVIDER_ERROR"
                       :cause condition)))))
      (%check-fetch-aborted signal)
      (let ((status (getf response :status)))
        (if (member status +redirect-statuses+)
            (error 'web-error
                   :message (format nil
                                    "web fetch refused a redirect response (HTTP ~d); the configured transport does not follow redirects"
                                    status)
                   :code "WEB_REDIRECT_BLOCKED")
            (%read-body options response (fetch-url-href url)))))))
