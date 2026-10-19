;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.apps.cli
  (:use #:cl)
  (:export
   #:cli-usage-error
   #:cli-usage-error-message
   #:parse-dsh-args
   #:dsh-invocation-mode
   #:dsh-invocation-profile
   #:dsh-invocation-patches
   #:dsh-invocation-args
   #:dsh-invocation-from-default-profile
   #:dsh-invocation-default-only
   #:render-config-schema-dump
   #:dump-config-schema-text))
