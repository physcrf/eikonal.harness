;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts' registers the provider and layers its settings
;;;; section, `provider.ts' carries the wire mapping and the provider class, and
;;;; `types.ts' the provider-private wire declarations.
;;;;
;;;; One service name is imported rather than written with a package prefix,
;;;; because it is the symbol a context matches a service by and two packages
;;;; writing the same spelling intern two different symbols: `web' (the seam this
;;;; provider registers into).
;;;;
;;;; `types.ts' declares no runtime value, so it produced no file here; the wire
;;;; shapes it names are read through EIKONAL.HARNESS.UTIL.JSON's plist model and the shape
;;;; is spelled out in PROVIDER.LISP's header and in its readers.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  HOST stays
;;;; qualified in the source files, as the sibling native packages keep it, so
;;;; the framework's shadowed names never reach this namespace; the schema
;;;; operators are imported from EIKONAL.HARNESS.NATIVE.CONFIG.

(defpackage #:eikonal.harness.native.web-search-deepseek
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:validation-error)
  (:import-from #:eikonal.harness.native.web
                #:web-search-provider
                #:web-search-provider-available-p
                #:web-search-provider-search
                #:web-error
                #:make-web-search-result
                #:make-web-search-source
                #:web-search-request-query
                #:+web-service-name+
                #:web-runtime-register-search-provider)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.message)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-stringify
                #:json-object-p
                #:json-object-field
                #:json-error)
  (:import-from #:eikonal.harness.util.http
                #:http-request)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:eikonal.harness.util.launch-environment
                #:launch-environment-of
                #:launch-environment-get
                #:launch-environment-entry-value)
  (:import-from #:eikonal.harness.native.credentials
                #:credential-ref
                #:credential-resolve
                #:resolved-credential-value)
  (:import-from #:eikonal.harness.native.agent
                #:agent-registry-current-initiator
                #:agent-session
                #:initiator-scope-disposed-error)
  (:import-from #:eikonal.harness.native.session
                #:session-append)
  (:export
   ;; the native service
   #:web-search-deepseek-service
   #:make-web-search-deepseek-service
   #:web-search-deepseek-service-context
   #:web-search-deepseek-service-web
   #:web-search-deepseek-service-fetch
   #:web-search-deepseek-service-credentials
   #:web-search-deepseek-service-agents
   #:web-search-deepseek-service-configuration
   #:web-search-deepseek-service-provider
   #:register-web-search-deepseek
   ;; the seam's dependency spelling, for a composition row
   #:+web-search-deepseek-inject+
   ;; the provider and its constructor
   #:deepseek-search-provider
   #:make-deepseek-search-provider
   ;; the stable id and the defaults
   #:+deepseek-provider-id+
   #:+deepseek-default-base-url+
   #:+deepseek-default-model+
   #:+deepseek-default-api-version+
   #:+deepseek-default-max-tokens+
   #:+deepseek-default-max-uses+
   ;; the response mapping, which the original exports from `provider.ts'
   #:citation-snippets
   #:map-anthropic-response
   ;; the service's configuration
   #:web-search-deepseek-config
   #:make-web-search-deepseek-config
   #:web-search-deepseek-config-api-key
   #:web-search-deepseek-config-api-key-env
   #:web-search-deepseek-config-base-url
   #:web-search-deepseek-config-model
   #:web-search-deepseek-config-api-version
   #:web-search-deepseek-config-max-tokens
   #:web-search-deepseek-config-max-uses
   #:web-search-deepseek-config-fetch
   #:resolve-configuration
   #:resolve-options
   #:+settings-namespace+
   #:+search-base-url-env+))
