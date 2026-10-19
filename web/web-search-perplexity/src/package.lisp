;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.web.web-search-perplexity
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify
                #:json-parse
                #:json-object-field
                #:json-object-p
                #:+empty-object+)
  (:import-from #:eikonal.harness.util.http
                #:http-request)
  (:import-from #:eikonal.harness.util.launch-environment
                #:launch-environment-get
                #:launch-environment-entry-value
                #:launch-environment-of)
  (:import-from #:eikonal.harness.web.web
                #:+web-service-name+
                #:make-web-search-request
                #:make-web-search-result
                #:make-web-search-source
                #:web-error
                #:web-runtime-register-search-provider
                #:web-search-provider
                #:web-search-provider-available-p
                #:web-search-provider-search
                #:web-search-request-max-results
                #:web-search-request-query)
  (:export
   #:web-search-perplexity
   #:validate-config
   #:+config-schema+
   #:+perplexity-provider-id+
   #:+perplexity-default-base-url+
   #:+perplexity-default-model+
   #:+perplexity-default-max-tokens+
   #:+user-agent+
   #:perplexity-search-provider
   #:make-perplexity-search-provider
   #:perplexity-search-provider-options
   #:map-perplexity-result
   #:map-perplexity-response
   #:make-perplexity-options))
