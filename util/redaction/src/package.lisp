;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.redaction
  (:use #:cl)
  (:export
   #:+redacted-text+
   #:*redaction-secret-values*
   #:redact-text
   #:redact-json-value
   #:secret-environment-values
   #:secret-environment-variable-p))
