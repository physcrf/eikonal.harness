;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.apps.cli
  (:use #:cl)
  (:export
   #:cli-usage-error
   #:cli-usage-error-message
   #:parse-dsh-args
   #:eikonal.harness.invocation-mode
   #:eikonal.harness.invocation-profile
   #:eikonal.harness.invocation-patches
   #:eikonal.harness.invocation-args
   #:eikonal.harness.invocation-from-default-profile
   #:eikonal.harness.invocation-default-only
   #:render-config-schema-dump
   #:dump-config-schema-text))
