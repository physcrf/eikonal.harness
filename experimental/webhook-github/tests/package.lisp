;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.webhook-github/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.experimental.webhook-github
                #:webhook-http-error
                #:webhook-http-error-status
                #:webhook-http-error-message
                #:read-bounded-utf8-body
                #:is-json-content-type
                #:required-header
                #:parse-github-payload
                #:verify-github-signature
                #:github-webhook-delivery
                #:assert-github-config)
  (:export #:run-tests #:webhook-github-suite))
