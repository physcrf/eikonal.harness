;;;; package.lisp --- the package of the host HTTP transport

(defpackage #:eikonal.harness.util.http
  (:use #:cl)
  (:export
   ;; the transport
   #:http-request
   #:*request-deadline-seconds*
   #:*stream-response-start-timeout-seconds*
   ;; conditions
   #:http-error
   #:http-error-code
   #:http-invalid-header-error
   #:http-invalid-header-error-name
   #:http-request-timeout-error
   #:http-request-timeout-error-seconds
   #:http-stream-start-timeout-error
   #:http-stream-idle-timeout-error
   #:http-stream-idle-timeout-error-seconds
   #:http-response-too-large-error
   #:http-response-too-large-error-max-bytes
   #:http-response-too-large-error-declared))
