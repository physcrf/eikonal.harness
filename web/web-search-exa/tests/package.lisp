;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.web.web-search-exa/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.web.web-search-exa
                #:web-search-exa
                #:map-exa-result
                #:map-exa-response
                #:make-exa-options
                #:make-exa-search-provider
                #:exa-search-provider-options)
  (:import-from #:eikonal.harness.web.web
                #:+web-service-name+
                #:web-runtime
                #:make-web-search-request
                #:web-error
                #:harness.error.message
                #:harness.error.code
                #:web-search-provider-available-p
                #:web-search-provider-search
                #:web-search-result-sources
                #:web-search-result-truncated
                #:web-search-source-url
                #:web-search-source-title
                #:web-search-source-snippet
                #:web-search-source-published-at
                #:web-runtime-search)
  (:export #:run-tests #:exa-suite))
