;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the tools, their
;;;; renderers, their presenters, and the refusals by the names a consumer would
;;;; read.  CORDIS, the web seam, the tool registry, the prompt registry, and the
;;;; scope layer are imported, because each fixture mounts or restricts one of
;;;; them; FIVEAM is used for the suite itself.
;;;;
;;;; The native native host is reached with its package prefix at each mount,
;;;; the way the sibling native suites do: only the bridge knows how a native
;;;; service is constructed from the instances a mount resolves.

(defpackage #:eikonal.harness.native.tool-web/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.tool-web)
  (:import-from #:eikonal.harness.util.test-support #:signalled-with)
  (:import-from #:host
                #:make-context
                #:context-get
                #:fiber-state
                #:fiber-error
                #:fiber-dispose)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:tool-runtime-execute
                #:tool-runtime-resolve
                #:wire-schemas
                #:resolved-tool-set-dispose
                #:tool-runtime-execution-mode
                #:tool-runtime-restrict)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble
                #:render-prompt)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-of
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.web
                #:+web-service-name+
                #:web-runtime
                #:web-runtime-register-search-provider
                #:web-runtime-register-fetch-provider
                #:web-search-provider
                #:web-search-provider-available-p
                #:web-search-provider-search
                #:web-fetch-provider
                #:web-fetch-provider-available-p
                #:web-fetch-provider-ready-p
                #:web-fetch-provider-fetch
                #:make-web-search-result
                #:make-web-search-source
                #:make-web-fetch-result
                #:make-web-fetch-html
                #:make-web-fetch-text
                #:web-search-request-query
                #:web-search-request-max-results
                #:web-fetch-request-url)
  (:import-from #:eikonal.harness.native.web-search-deepseek
                #:make-deepseek-search-provider
                #:+deepseek-provider-id+)
  (:import-from #:eikonal.harness.native.web-fetch-http
                #:make-http-fetch-provider
                #:+local-fetch-provider-id+)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p)
  (:export #:run-tests))
