;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `index.ts' registers the plugin and states the configuration
;;;; schema, `search.ts' carries the `web_search' tool, `fetch.ts' the `web_fetch'
;;;; tool and its turndown configuration, and `trust.ts' the shared notice.
;;;;
;;;; Four service names are imported rather than written with a package prefix,
;;;; because each is the symbol a context matches a service by and two packages
;;;; writing the same spelling intern two different symbols: `tools' (the tool
;;;; registry this module registers into), `web' (the seam it executes through),
;;;; and `system-prompt' (the registry that carries its guidance).  The harness
;;;; error base is imported for the same reason: the refusals here extend it and
;;;; read its code and message through the same readers.
;;;;
;;;; HOST and PLUMP stay qualified in the source files, as the sibling service
;;;; packages keep the first, so the framework's shadowed names never reach this
;;;; namespace; the schema operators are imported from
;;;; EIKONAL.HARNESS.NATIVE.CONFIG.  The native service protocol is USEd because
;;;; this module defines one service whose ACTIVATE/DEACTIVATE are
;;;; specializations.

(defpackage #:eikonal.harness.native.tool-web
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:defconfig)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:harness.error
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-definition-plist
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-value->json)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.web
                #:+web-service-name+
                #:web-runtime-fetch-ready-p
                #:make-web-fetch-request
                #:make-web-search-request
                #:make-web-search-result
                #:web-error
                #:web-fetch-body-content
                #:web-fetch-body-kind
                #:web-fetch-result-body
                #:web-fetch-result-status-code
                #:web-fetch-result-truncated
                #:web-fetch-result-url
                #:web-runtime-fetch
                #:web-runtime-search
                #:web-search-result-content
                #:web-search-result-sources
                #:web-search-result-truncated
                #:web-search-source-published-at
                #:web-search-source-snippet
                #:web-search-source-title
                #:web-search-source-url)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:fuse-abort-signals
                #:make-abort-signal)
  (:export
   ;; the native service
   #:tool-web-service
   #:make-tool-web-service
   #:tool-web-service-context
   #:tool-web-service-services
   #:tool-web-service-configuration
   #:register-tool-web
   #:tool-web-config
   #:make-tool-web-config
   #:tool-web-config-search
   #:tool-web-config-fetch
   #:tool-web-config-search-max-results
   #:tool-web-config-search-max-queries
   #:tool-web-config-search-summary-max-chars
   #:tool-web-config-fetch-timeout-ms
   #:tool-web-config-search-timeout-ms
   #:tool-web-config-fetch-max-output-chars

   ;; the module's names and defaults
   #:+tool-web-name+
   #:+tool-web-inject+
   #:+default-web-tool-timeout-ms+
   #:+default-fetch-max-output-chars+

   ;; the shared trust notice
   #:+external-web-content-notice+

   ;; `web_search'
   #:+web-search-max-queries+
   #:+web-search-max-results+
   #:parse-search-args
   #:format-search-output
   #:present-search-call
   #:present-search-result
   #:search-meta-from-value
   #:search-meta-from-result
   #:apply-web-search-tool

   ;; `web_fetch'
   #:check-fetch-url
   #:format-fetch-output
   #:present-fetch-call
   #:present-fetch-result
   #:fetch-meta-from-value
   #:fetch-meta-from-result
   #:apply-web-fetch-tool

   ;; the HTML-to-Markdown conversion, which the fetch tests exercise directly
   #:exceeds-conversion-depth
   #:html-to-markdown

   ;; the refusals this module authors itself
   #:tool-web-error
   #:tool-web-error-code
   #:tool-web-config-error
   #:tool-web-invalid-argument-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-signal))
