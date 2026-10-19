;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.telemetry.otel
  (:use #:cl)
  (:export
   #:+default-timeout-millis+
   #:+compressions+
   #:parse-otlp-headers
   #:log-transport-options
   #:event-scalar-p
   #:valid-event-attributes-p
   #:normalize-event-record))
