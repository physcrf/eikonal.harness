;;;; package.lisp --- test package definition

(defpackage #:dsh.telemetry.otel/tests
  (:use #:cl #:fiveam #:dsh.telemetry.otel)
  (:export #:run-tests #:otel-suite))
