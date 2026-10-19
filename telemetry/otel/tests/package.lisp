;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.telemetry.otel/tests
  (:use #:cl #:fiveam #:eikonal.harness.telemetry.otel)
  (:export #:run-tests #:otel-suite))
