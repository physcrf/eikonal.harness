;;;; host-http.lisp --- `$.http.fetch' over the host transport
;;;;
;;;; Port of the `http.fetch' op of `createHostOps' in
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts'.  A mod's request is
;;;; one bounded exchange: the transport enforces the byte ceiling, and this table
;;;; only maps the mod-facing shape onto it and back.
;;;;
;;;; Differences from the original:
;;;;   The transport is an argument
;;;;     `fetch' is the global in the original; here it is HOST-HTTP-OPS's argument,
;;;;     so a deployment passes the transport it composed and a case passes a stub.
;;;;     The default is this host's own `http-request'.
;;;;   The timeout is not raced here
;;;;     The transport's own whole-exchange bound applies; a numeric `timeoutMs'
;;;;     selects the idle bound the transport reads for a streaming request and is
;;;;     otherwise ignored, which is one bound instead of two racing ones.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +http-max-bytes+ (* 4 1024 1024)
  "Largest response body `$.http.fetch' accepts, Claude Code's own limit.")

(defun %http-headers (headers)
  "HEADERS as a JSON object of lower-case names to values.

The transport answers an alist of `(name . value)'; a repeated field is already
joined by it.  The original's object preserves the library's spelling, and names
are compared without regard to case, so downcasing here changes nothing a reader
can observe."
  (let ((object '()))
    (dolist (pair (coerce (or headers '()) 'list))
      (push (string-downcase (string (car pair))) object)
      (push (cdr pair) object))
    (nreverse object)))

(defun host-http-ops (&key (fetch #'eikonal.harness.util.http:http-request)
                           (process-timeout-ms 30000))
  "The `http.fetch' handler, as a function of the op name.

FETCH is the transport: a function of one request plist answering
`(:status … :headers … :body …)'.  PROCESS-TIMEOUT-MS is the default wait a
request's `init.timeoutMs' falls back to."
  (declare (ignore process-timeout-ms))
  (lambda (op)
    (when (equal op "http.fetch")
      (lambda (input context)
        (let* ((url (json-object-field input "url"))
               (init (or (json-object-field input "init") '()))
               (method (json-object-field init "method"))
               (headers (json-object-field init "headers"))
               (body (json-object-field init "body"))
               (timeout (json-object-field init "timeoutMs")))
          (unless (and (stringp url) (plusp (length url)))
            (error "$.http.fetch url must be a non-empty string"))
          (let ((response
                  (funcall fetch
                           (append (list :url url
                                         :method (if (stringp method)
                                                     (intern (string-upcase method) :keyword)
                                                     :get)
                                         :max-bytes +http-max-bytes+
                                         :headers (loop for (name value) on (or headers '()) by #'cddr
                                                        collect (cons (string-downcase (string name))
                                                                      (princ-to-string value))))
                                   (when (stringp body) (list :body body))
                                   (when (numberp timeout)
                                     (list :idle-timeout-seconds (/ timeout 1000)))))))
            (let ((status (getf response :status)))
              (list "status" status
                    "ok" (and (integerp status) (<= 200 status 299))
                    "headers" (%http-headers (getf response :headers))
                    "text" (or (getf response :body) "")))))))))
