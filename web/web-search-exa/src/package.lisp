;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.web.web-search-exa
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
                #:web-search-request-query
                #:web-search-source-published-at
                #:web-search-source-snippet
                #:web-search-source-title
                #:web-search-source-url
                #:web-search-result-sources
                #:web-search-result-truncated)
  (:export
   #:web-search-exa
   #:validate-config
   #:+config-schema+
   #:+exa-provider-id+
   #:+exa-default-base-url+
   #:+exa-default-search-type+
   #:+exa-default-highlights-per-result+
   #:+user-agent+
   #:exa-search-provider
   #:make-exa-search-provider
   #:exa-search-provider-options
   #:map-exa-result
   #:map-exa-response
   #:make-exa-options))
