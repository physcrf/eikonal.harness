;;;; messages-transport.lisp --- HTTP and in-band Messages failures
;;;;
;;;; Port of `protocols/messages/transport.ts`.  Every Messages failure reaches
;;;; the caller as one provider-neutral LlmError with a stable code, whether it
;;;; arrived as a non-success HTTP response or as an `error` event inside a
;;;; successful stream, which is what makes retry and recovery decisions uniform.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The headers are a plist
;;;;     `headers?.get(name)` is HTTP-HEADER-VALUE over the response's own header
;;;;     plist, matched without regard to case.  The in-band call site passes no
;;;;     headers, which is the original's `undefined` too.
;;;;
;;;;   A fractional delay is a rational
;;;;     `Number(retry) * 1000` keeps a fraction, and this port keeps it as a
;;;;     rational because the caller only asks whether the delay is positive and
;;;;     finite.  A `Retry-After` above 2^53 milliseconds is not reachable: the
;;;;     original's `Number.isFinite` admits anything a double holds, and a delay
;;;;     that large is three hundred million years.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun messages-provider-error-detail (raw)
  "The provider error fields of RAW that bounded Files recovery reads.

Only code, type, and message are joined, and only when they are strings: nothing
else about the response is trusted, and a non-string field is dropped rather than
rendered."
  (let ((error (%wire-field raw "error")))
    (if (%wire-object-p error)
        (format nil "~{~a~^ ~}"
                (remove-if-not #'stringp (list (%wire-field error "code")
                                               (%wire-field error "type")
                                               (%wire-field error "message"))))
        "")))

(defun %decimal-number (value)
  "VALUE read as a non-negative decimal number, or NIL.

The form is `/^\\d+(?:\\.\\d+)?$/`, which is what an HTTP `Retry-After` states a
delay in when it states one at all."
  (when (and (stringp value) (plusp (length value)))
    (let ((dot (position #\. value)))
      (handler-case
          (cond ((null dot) (parse-integer value))
                ((or (zerop dot) (= dot (1- (length value)))) nil)
                ;; A decimal is a double, as the original's `Number(retry) * 1000'
                ;; produces: keeping the exact ratio here would carry a value with
                ;; no JSON spelling into the failure chunk, where the lossless
                ;; snapshot refuses it and replaces the provider's error.
                (t (coerce (+ (parse-integer value :end dot)
                              (/ (parse-integer value :start (1+ dot))
                                 (expt 10 (- (length value) (1+ dot)))))
                           'double-float)))
        (error () nil)))))

(defun %retry-after-ms (value)
  "The delay an HTTP `Retry-After` VALUE states in milliseconds, or NIL.

A decimal number is a number of seconds and anything else is read as an instant,
whose delay is how far in the future it is.  A delay already past, or one stated
unreadably, is not a delay."
  (when (and (stringp value) (plusp (length value)))
    (let ((delay (let ((seconds (%decimal-number value)))
                   (if seconds
                       (* seconds 1000)
                       (let ((instant (%parse-instant-seconds value)))
                         (and instant (- (* instant 1000) (cosmokit:now-milliseconds))))))))
      (and delay (%finite-real-p delay) (plusp delay) delay))))

(defun messages-provider-error (raw status &optional headers)
  "Classify one provider error without trusting arbitrary response fields.

RAW is the decoded response or the in-band error event, STATUS the HTTP status
when the error preceded streaming, and HEADERS the response's own header plist or
NIL.  The answer is the stable error the runtime and the retry plugin route on."
  (let* ((envelope (if (%wire-object-p raw) raw nil))
         (error (let ((candidate (%wire-field envelope "error")))
                  (if (%wire-object-p candidate) candidate nil)))
         (message (or (let ((candidate (%wire-field error "message")))
                        (and (stringp candidate) candidate))
                      (format nil "DeepSeek Messages request failed (~a)"
                              (if status status "stream error"))))
         (type (let ((candidate (%wire-field error "type")))
                 (if (stringp candidate) candidate "")))
         (detail (format nil "~a ~a ~a"
                         type
                         (let ((candidate (%wire-field error "code")))
                           (if (stringp candidate) candidate ""))
                         message))
         (code (cond ((or (eql status 401) (eql status 403)
                          (member type '("authentication_error" "permission_error")
                                  :test #'equal))
                      "AUTH")
                     ((or (eikonal.harness.native.llm:is-quota-exceeded-error detail) (eql status 402))
                      eikonal.harness.native.llm:+quota-exceeded-code+)
                     ((or (eql status 429) (equal type "rate_limit_error")) "RATE_LIMIT")
                     ((eikonal.harness.native.llm:is-context-window-exceeded-error detail)
                      eikonal.harness.native.llm:+context-window-exceeded-code+)
                     ((or (eql status 400) (eql status 413) (equal type "invalid_request_error"))
                      "INVALID_REQUEST")
                     ((or (and status (>= status 500))
                          (member type '("api_error" "overloaded_error") :test #'equal))
                      "SERVER")
                     (t (if status (format nil "HTTP_~a" status) "SERVER"))))
         (id (and headers (or (http-header-value headers "request-id")
                              (http-header-value headers "x-request-id")
                              (http-header-value headers "x-deepseek-request-id")))))
    (eikonal.harness.native.llm:make-llm-error message code
                                :status status
                                :request-id (and id (plusp (length id)) id)
                                :provider-retry-after-ms
                                (%retry-after-ms
                                 (and headers (http-header-value headers "retry-after"))))))
