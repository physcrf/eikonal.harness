;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.telemetry-otel
  (:use #:cl)
  (:export
   #:+default-timeout-millis+
   #:+compressions+
   #:parse-otlp-headers
   #:log-transport-options
   #:event-scalar-p
   #:valid-event-attributes-p
   #:normalize-event-record))
