;;;; package.lisp --- the package of the host HTTP transport

(defpackage #:eikonal.harness.util.http
  (:use #:cl)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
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
   #:http-request-aborted-error
   #:http-request-aborted-error-reason
   #:http-response-too-large-error
   #:http-response-too-large-error-max-bytes
   #:http-response-too-large-error-declared))
