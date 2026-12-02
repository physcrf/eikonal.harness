;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.telemetry-otel/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.telemetry-otel)
  (:export #:run-tests #:otel-suite))
