;;;; package.lisp --- package definition
;;;;
;;;; Port of EIKONAL.HARNESS.WEB.WEB.  The package is the native port's own, and
;;;; the native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; +WEB-SERVICE-NAME+ is imported, not redefined
;;;;   It is the key a consumer resolves the service by, and two packages
;;;;   spelling the same name intern two different symbols.  The tree row maps the
;;;;   native service to this exact symbol through the adapter's `:provide'
;;;;   alist, so both sides must name one symbol.  The legacy protocol generics
;;;;   and registry accessors are specialized in INDEX.LISP for the same reason:
;;;;   a consumer that has not switched its imports keeps working.
;;;;
;;;; The harness error base is imported rather than re-authored: `WebError'
;;;; extends `HarnessError' upstream, so the port's condition is a subclass of
;;;; the llm seam's base and reads its code and message through the same
;;;; readers.  The launch-environment seam supplies the two operational
;;;; overrides the original reads from `process.env'.
;;;;
;;;; CORDIS stays qualified at each site, as the sibling native service packages
;;;; keep it, so the framework's shadowed `provide' never reaches this namespace.

(defpackage #:eikonal.harness.native.web
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:harness.error.cause)
  (:import-from #:eikonal.harness.util.launch-environment
                #:launch-environment-of
                #:launch-environment-get
                #:launch-environment-entry-value)
  (:import-from #:eikonal.harness.web.web
                #:+web-service-name+)
  (:export
   ;; the service name and the operational overrides
   #:+web-service-name+
   #:+search-provider-env+
   #:+fetch-provider-env+

   ;; the native service and its constructor arguments
   #:web-runtime
   #:make-web-runtime
   #:web-runtime-context
   #:web-runtime-configuration
   #:web-runtime-environment
   #:web-runtime-disposers

   ;; request and result vocabulary
   #:web-search-request
   #:make-web-search-request
   #:web-search-request-p
   #:web-search-request-query
   #:web-search-request-max-results
   #:web-search-source
   #:make-web-search-source
   #:web-search-source-p
   #:web-search-source-url
   #:web-search-source-title
   #:web-search-source-snippet
   #:web-search-source-published-at
   #:web-search-result
   #:make-web-search-result
   #:web-search-result-p
   #:web-search-result-content
   #:web-search-result-sources
   #:web-search-result-truncated
   #:web-fetch-request
   #:make-web-fetch-request
   #:web-fetch-request-p
   #:web-fetch-request-url
   #:web-fetch-body
   #:web-fetch-body-p
   #:web-fetch-body-kind
   #:web-fetch-body-content
   #:make-web-fetch-html
   #:make-web-fetch-text
   #:web-fetch-result
   #:make-web-fetch-result
   #:web-fetch-result-p
   #:web-fetch-result-url
   #:web-fetch-result-status-code
   #:web-fetch-result-body
   #:web-fetch-result-truncated

   ;; the provider protocol
   #:web-provider
   #:web-provider-id
   #:web-search-provider
   #:web-search-provider-available-p
   #:web-search-provider-search
   #:web-fetch-provider
   #:web-fetch-provider-ready-p
   #:web-search-provider-ready-p
   #:web-runtime-fetch-ready-p
   #:web-runtime-search-ready-p
   #:web-fetch-provider-available-p
   #:web-fetch-provider-fetch

   ;; the service
   #:web-runtime-register-search-provider
   #:web-runtime-register-fetch-provider
   #:web-runtime-search
   #:web-runtime-fetch

   ;; the error
   #:web-error))
