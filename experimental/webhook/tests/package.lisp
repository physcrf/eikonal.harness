;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.webhook/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.webhook
                #:make-verified-webhook-delivery
                #:verified-webhook-delivery-kind
                #:snapshot-delivery
                #:make-webhook-rule
                #:make-webhook-runtime
                #:webhook-register
                #:webhook-dispatch
                #:webhook-close
                #:webhook-runtime-closing-p
                #:webhook-rule-count)
  (:export #:run-tests #:webhook-suite))
