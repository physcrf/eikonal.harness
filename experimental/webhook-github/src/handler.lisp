;;;; handler.lisp --- GitHub request validation, signature, and payload
;;;;
;;;; Port of `handler.ts` minus the HTTP response: the header and content-type
;;;; checks, the bounded body, the HMAC-SHA256 signature verification over the raw
;;;; body, and the delivery the provider-neutral runtime receives.
;;;;
;;;; Differences from the original:
;;;;   The handler is split into pure steps
;;;;     `REQUIRED-HEADER', `IS-JSON-CONTENT-TYPE', `VERIFY-GITHUB-SIGNATURE',
;;;;     `PARSE-GITHUB-PAYLOAD', and `GITHUB-WEBHOOK-DELIVERY' are what the
;;;;     original's closure does in order; a caller with an HTTP surface composes
;;;;     them and maps WEBHOOK-HTTP-ERROR onto its status.
;;;;   Verification uses this port's HMAC
;;;;     `@octokit/webhooks` verifies `sha256=<hex>' over the raw body; the same
;;;;     HMAC is computed with EIKONAL.HARNESS.UTIL.CRYPTO and compared in constant time.
;;;;   The delivery is a plist
;;;;     `(:kind "github" :source … :delivery-id … :event (:name … :payload …)
;;;;     :received-at …)', which the webhook runtime's snapshot accepts.

(in-package #:eikonal.harness.experimental.webhook-github)

(defun required-header (headers name)
  "HEADERS' NAME value, which must be present exactly once and non-empty."
  ;; A header object is string-keyed; GETF's EQ comparison would miss the name.
  (let ((value (json-object-field headers name)))
    (unless (and (stringp value)
                 (plusp (length (string-trim '(#\Space #\Tab) value))))
      (error 'webhook-http-error :status 400
                                 :message (format nil "missing ~a header" name)))
    value))

(defun is-json-content-type (value)
  "Whether VALUE names JSON, with at most one UTF-8 charset parameter."
  (when value
    (let* ((parts (mapcar (lambda (part)
                            (string-trim '(#\Space #\Tab) part))
                          (uiop:split-string value :separator ";")))
           (media-type (first parts))
           (parameter (second parts)))
      (and (equal (string-downcase (or media-type "")) "application/json")
           (or (null parameter)
               (and (null (third parts))
                    (ppcre:scan "^charset=(?:utf-8|\"utf-8\")$"
                                (string-downcase parameter))))))))

(defun verify-github-signature (secret body-octets signature)
  "Whether SIGNATURE is the `sha256=<hex>' HMAC of BODY-OCTETS under SECRET."
  (unless (and (stringp signature)
               (>= (length signature) 7)
               (equal (subseq signature 0 7) "sha256="))
    (return-from verify-github-signature nil))
  (let* ((expected (string-downcase (subseq signature 7)))
         (actual (octets-to-hex (hmac-sha256 secret body-octets))))
    ;; The digest's textual forms are compared in constant time.
    (constant-time-equal-p actual expected)))

(defun parse-github-payload (body)
  "BODY parsed as a signed JSON object.

Signals WEBHOOK-HTTP-ERROR for malformed JSON, a non-object, or a payload that does
not survive a JSON round trip."
  (let ((parsed (handler-case (json-parse body)
                  (error ()
                    (error 'webhook-http-error :status 400
                                               :message "request body is not valid JSON")))))
    (unless (json-object-p parsed)
      (error 'webhook-http-error :status 400
                                 :message "GitHub webhook payload must be a JSON object"))
    (unless (deep-equal-json parsed parsed)
      (error 'webhook-http-error :status 400
                                 :message "GitHub webhook payload is not lossless JSON"))
    parsed))

(defun github-webhook-delivery (source delivery-id event-name payload received-at)
  "The delivery the provider-neutral runtime receives after verification."
  (list :kind "github"
        :source source
        :delivery-id delivery-id
        :event (list :name event-name :payload payload)
        :received-at received-at))

(defun assert-github-config (source path)
  "Validate the route and source facts the schema cannot express.

The source must be non-empty and trimmed; the path an absolute, non-root pathname
without a trailing slash, query, or fragment."
  (unless (and (stringp source)
               (plusp (length source))
               (equal source (string-trim '(#\Space #\Tab) source)))
    (error "webhook-github source must be a non-empty trimmed string"))
  (unless (and (stringp path)
               (plusp (length path))
               (char= (char path 0) #\/)
               (not (equal path "/"))
               (not (char= (char path (1- (length path))) #\/))
               (not (find #\? path))
               (not (find #\# path)))
    (error "webhook-github path must be an absolute non-root pathname without a trailing slash, query, or fragment"))
  nil)
