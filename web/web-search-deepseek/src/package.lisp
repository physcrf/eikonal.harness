;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts` registers the provider and layers its settings
;;;; section, `provider.ts' carries the wire mapping and the provider class, and
;;;; `types.ts' the provider-private wire declarations.
;;;;
;;;; Four service names are imported rather than written with a package prefix,
;;;; because each is the symbol a context matches a service by and two packages
;;;; writing the same spelling intern two different symbols: `web' (the seam this
;;;; provider registers into), `settings', `credentials', and the agents service
;;;; name.  The last two are the planes `ctx.get' reads upstream by string.
;;;;
;;;; `types.ts' declares no runtime value, so it produced no file here; the wire
;;;; shapes it names are read through DSH.UTIL.JSON's plist model and the shape
;;;; is spelled out in PROVIDER.LISP's header and in its readers.

(defpackage #:dsh.web.web-search-deepseek
  (:use #:cl)
  (:import-from #:dsh.web.web
                #:web-search-provider
                #:web-search-provider-available-p
                #:web-search-provider-search
                #:web-error
                #:make-web-search-result
                #:make-web-search-source
                #:web-search-request-query
                #:+web-service-name+
                #:web-runtime-register-search-provider)
  (:import-from #:dsh.llm.llm
                #:harness-error-message)
  (:import-from #:dsh.util.json
                #:json-parse
                #:json-stringify
                #:json-object-p
                #:json-object-field
                #:json-error)
  (:import-from #:dsh.util.http
                #:http-request)
  (:import-from #:dsh.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:dsh.util.launch-environment
                #:launch-environment-of
                #:launch-environment-get
                #:launch-environment-entry-value)
  (:import-from #:dsh.credentials.credentials
                #:credentials
                #:credential-ref
                #:credential-resolve
                #:resolved-credential-value)
  (:import-from #:dsh.settings.settings
                #:settings
                #:settings-install-section)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent-registry-current-initiator
                #:agent-session
                #:initiator-scope-disposed-error)
  (:import-from #:dsh.core.session
                #:session-append)
  (:export
   ;; the Cordis plugin, registered under this name
   #:web-search-deepseek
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
   ;; the plugin's configuration
   #:+config-schema+
   #:resolve-options
   #:+settings-namespace+
   #:+search-base-url-env+))