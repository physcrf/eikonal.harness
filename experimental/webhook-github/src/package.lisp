;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.webhook-github
  (:use #:cl)
  (:import-from #:eikonal.harness.util.crypto
                #:constant-time-equal-p
                #:hmac-sha256
                #:octets-to-hex
                #:string-to-octets)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p
                #:json-parse)
  (:export
   #:webhook-http-error
   #:webhook-http-error-status
   #:webhook-http-error-message
   #:read-bounded-utf8-body
   #:is-json-content-type
   #:required-header
   #:parse-github-payload
   #:verify-github-signature
   #:github-webhook-delivery
   #:assert-github-config))
