;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.webhook-github
  (:use #:cl)
  (:import-from #:dsh.util.crypto
                #:constant-time-equal-p
                #:hmac-sha256
                #:octets-to-hex
                #:string-to-octets)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.json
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
