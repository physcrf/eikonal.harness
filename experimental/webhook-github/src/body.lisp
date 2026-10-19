;;;; body.lisp --- bounded raw body intake
;;;;
;;;; Port of `packages/experimental/webhook-github/src/body.ts': the HTTP refusal
;;;; whose message is safe to return, and reading one request body as exact,
;;;; bounded UTF-8 text.
;;;;
;;;; Differences from the original:
;;;;   The request is a plist
;;;;     A handler receives `(:method … :headers … :body OCTETS [:complete-p BOOL])';
;;;;     this port's webserver surface is not ported, so the intake takes the
;;;;     pieces a handler would already have in hand.
;;;;   UTF-8 validity is checked by decoding
;;;;     `OCTETS-TO-STRING' with a fatal external format signals on malformed bytes,
;;;;     which is the original's `TextDecoder({fatal: true})'.

(in-package #:eikonal.harness.experimental.webhook-github)

(define-condition webhook-http-error (error)
  ((status :initarg :status :reader webhook-http-error-status)
   (message :initarg :message :reader webhook-http-error-message))
  (:report (lambda (condition stream)
             (write-string (webhook-http-error-message condition) stream))))

(defparameter +content-length-scanner+
  (ppcre:create-scanner "^(0|[1-9][0-9]*)$")
  "A decimal Content-Length, without signs or leading zeros.")

(defun %content-length (request)
  "REQUEST's declared Content-Length, or NIL when it states none."
  ;; Headers are a string-keyed object, so the member is read by name; GETF's EQ
  ;; comparison would miss every key a caller built itself.
  (let ((value (eikonal.harness.util.json:json-object-field (getf request :headers) "content-length")))
    (when value
      (unless (ppcre:scan +content-length-scanner+ value)
        (error 'webhook-http-error :status 400 :message "invalid Content-Length"))
      (let ((length (parse-integer value)))
        (unless (<= length most-positive-fixnum)
          (error 'webhook-http-error :status 413 :message "request body is too large"))
        length))))

(defun read-bounded-utf8-body (request max-body-bytes)
  "REQUEST's body as UTF-8 text, refusing a body over MAX-BODY-BYTES.

Signals WEBHOOK-HTTP-ERROR for an invalid declared length, an oversized body, an
aborted body, or bytes that are not valid UTF-8."
  (let ((declared (%content-length request)))
    (when (and declared (> declared max-body-bytes))
      (error 'webhook-http-error :status 413 :message "request body is too large")))
  (let ((octets (getf request :body)))
    (unless (vectorp octets)
      (error 'webhook-http-error :status 400 :message "request body was aborted"))
    (when (> (length octets) max-body-bytes)
      (error 'webhook-http-error :status 413 :message "request body is too large"))
    (unless (getf request :complete-p t)
      (error 'webhook-http-error :status 400 :message "request body was aborted"))
    ;; Decoding is not enough: a lenient decoder may substitute a replacement
    ;; character without signaling.  Encoding the result back and comparing the
    ;; octets is what proves the bytes were valid UTF-8.
    (handler-case
        (let ((text (sb-ext:octets-to-string octets :external-format :utf-8)))
          (unless (equalp (string-to-octets text) octets)
            (error 'webhook-http-error :status 400
                                       :message "request body is not valid UTF-8"))
          text)
      (webhook-http-error (condition) (error condition))
      (error ()
        (error 'webhook-http-error :status 400
                                   :message "request body is not valid UTF-8")))))
