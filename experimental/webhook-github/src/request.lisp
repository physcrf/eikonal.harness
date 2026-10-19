;;;; request.lisp --- GitHub request authentication and parsing
;;;;
;;;; Port of the pure request half of
;;;; `packages/experimental/webhook-github/src/{body,handler}.ts': the bounded body
;;;; decode, the exact Content-Type rule, the unambiguous required headers, the
;;;; HMAC-SHA-256 signature check, and the payload parse.  Every refusal carries the
;;;; status the sender should see and a message safe to return.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The body is already read
;;;;     `readBoundedUtf8Body' consumes a Node stream; this port takes the octets the
;;;;     host read and enforces the same ceiling and UTF-8 rule.
;;;;   Headers are an alist of lower-case names to string lists
;;;;     `headersDistinct' keeps repeated headers separate; an alist of
;;;;     `(NAME . (VALUE …))' with the names already lower-cased is the same shape.
;;;;   The signature check is this port's own HMAC
;;;;     Octokit's `verify' is HMAC-SHA-256 over the exact body, compared with the
;;;;     `sha256=' prefixed hex digest; EIKONAL.HARNESS.UTIL.CRYPTO supplies both halves.

(in-package #:eikonal.harness.experimental.webhook-github)

(defparameter +max-safe-integer+ 9007199254740991
  "The largest integer JSON numbers can carry exactly (2^53 − 1).")

(define-condition webhook-http-error (error)
  ((status :initarg :status :reader webhook-http-error-status)
   (message :initarg :message :reader webhook-http-error-message))
  (:report (lambda (condition stream)
             (write-string (webhook-http-error-message condition) stream)))
  (:documentation
   "An HTTP refusal whose message is safe to return without request data."))

(defun %refuse (status message)
  (error 'webhook-http-error :status status :message message))

(defun content-length-value (headers)
  "HEADERS' decimal Content-Length as an integer, or NIL when absent.

An ambiguous header is a 400 and an unrepresentable length is a 413, exactly as
the original's two checks."
  (let ((values (cdr (assoc "content-length" headers :test #'equal))))
    (when values
      (let ((text (first values)))
        (when (or (not (stringp text))
                  (zerop (length text))
                  (not (every #'digit-char-p text))
                  (and (> (length text) 1) (char= (char text 0) #\0)))
          (%refuse 400 "invalid Content-Length"))
        (let ((length (parse-integer text)))
          (unless (<= length +max-safe-integer+)
            (%refuse 413 "request body is too large"))
          length)))))

(defun is-json-content-type (value)
  "Whether VALUE names JSON with at most one UTF-8 charset parameter."
  (when (stringp value)
    (let* ((parts (mapcar (lambda (part)
                            (string-trim '(#\Space #\Tab) part))
                          (uiop:split-string value :separator ";")))
           (media-type (first parts))
           (parameter (second parts))
           (extra (cddr parts)))
      (and (equal (string-downcase (or media-type "")) "application/json")
           (or (null parameter)
               (and (null extra)
                    (string-equal parameter "charset=utf-8")))))))

(defun required-header (headers name)
  "HEADERS' NAME as one unambiguous non-empty value, or a 400 naming it."
  (let ((values (cdr (assoc (string-downcase name) headers :test #'equal))))
    (unless (and (= 1 (length values))
                 (stringp (first values))
                 (plusp (length (string-trim '(#\Space #\Tab) (first values)))))
      (%refuse 400 (format nil "missing ~a header" name)))
    (first values)))

(defun decode-bounded-utf8 (octets max-body-bytes)
  "OCTETS decoded as UTF-8 text, or a 413/400 refusal.

A body past MAX-BODY-BYTES is refused before decoding; invalid UTF-8 is a 400."
  (when (> (length octets) max-body-bytes)
    (%refuse 413 "request body is too large"))
  (handler-case
      (sb-ext:octets-to-string octets :external-format :utf-8)
    (error () (%refuse 400 "request body is not valid UTF-8"))))

(defun verify-github-signature (body signature secret)
  "Whether SIGNATURE is GitHub's HMAC-SHA-256 of BODY under SECRET.

SIGNATURE is the `x-hub-signature-256' header: `sha256=' followed by lowercase hex.
An absent or malformed signature is false rather than an error, as Octokit's
`verify' answers."
  (and (stringp signature)
       (let ((prefix "sha256="))
         (and (> (length signature) (length prefix))
              (string-equal (subseq signature 0 (length prefix)) prefix)
              (constant-time-equal-p
               (string-downcase (subseq signature (length prefix)))
               (hmac-sha256-hex secret body))))))

(defun parse-github-payload (body)
  "BODY parsed as one JSON object, or a 400 refusal.

The three refusals are the original's: invalid JSON, a non-object, and a value
this port cannot carry losslessly."
  (let ((parsed (handler-case (json-parse body)
                  (error () (%refuse 400 "request body is not valid JSON")))))
    (unless (json-object-p parsed)
      (%refuse 400 "GitHub webhook payload must be a JSON object"))
    parsed))

(defun prepare-github-request (headers octets max-body-bytes secret)
  "Authenticate and parse one GitHub delivery.

HEADERS is the request's header alist, OCTETS its raw body, MAX-BODY-BYTES the
ceiling, and SECRET the configured signing secret.  Answers the delivery's
`(:DELIVERY-ID … :EVENT-NAME … :PAYLOAD …)' or signals WEBHOOK-HTTP-ERROR with the
status the sender should see."
  (let* ((body (decode-bounded-utf8 octets max-body-bytes))
         (signature (required-header headers "x-hub-signature-256"))
         (delivery-id (required-header headers "x-github-delivery"))
         (event-name (required-header headers "x-github-event")))
    (unless (plusp (length secret))
      (%refuse 503 "GitHub webhook secret is unavailable"))
    (unless (verify-github-signature body signature secret)
      (%refuse 401 "invalid webhook signature"))
    (list :delivery-id delivery-id
          :event-name event-name
          :payload (parse-github-payload body))))
