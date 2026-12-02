;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of eikonal.harness.telemetry.otel.  The package is renamed to eikonal.harness.native.telemetry-otel, so the
;;;; condition classes, the structure, and every exported key this module owns
;;;; are re-homed here rather than in the legacy package.  There is no bridge:
;;;; a consumer loads this system by its native name and reads the native
;;;; package's symbols directly.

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
