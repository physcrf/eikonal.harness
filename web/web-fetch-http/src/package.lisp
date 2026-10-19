;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `index.ts' registers the provider, `provider.ts' carries the
;;;; provider class and the capped read, `network.ts' the public-address policy,
;;;; and `policy.ts' the network-free URL and content-type policy.
;;;;
;;;; Two service names are imported rather than written with a package prefix,
;;;; because each is the symbol a context matches a service by and two packages
;;;; writing the same spelling intern two different symbols: `web' (the seam this
;;;; provider registers into) and the `web-error' it signals through.
;;;;
;;;; `network.ts' declares the address vocabulary and `policy.ts' the URL and
;;;; content-type helpers; both are values this module exports, so the tests can
;;;; resolve them by the names a consumer would read.
;;;;
;;;; CORDIS and SCHEMASTERY stay qualified in the source files, as the sibling
;;;; service packages keep them, so the framework's shadowed names never reach
;;;; this namespace.

(defpackage #:eikonal.harness.web.web-fetch-http
  (:use #:cl)
  (:import-from #:eikonal.harness.web.web
                #:web-fetch-provider
                #:web-fetch-provider-available-p
                #:web-fetch-provider-fetch
                #:web-error
                #:make-web-fetch-result
                #:make-web-fetch-html
                #:make-web-fetch-text
                #:web-fetch-request-url
                #:+web-service-name+
                #:web-runtime-register-fetch-provider)
  (:import-from #:eikonal.harness.util.http
                #:http-request)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:babel
                #:string-size-in-octets
                #:list-character-encodings)
  (:export
   ;; the Cordis plugin, registered under this name
   #:web-fetch-http
   ;; the provider and its constructor
   #:http-fetch-provider
   #:make-http-fetch-provider
   ;; the stable id and the defaults
   #:+local-fetch-provider-id+
   #:+default-user-agent+
   #:+default-max-response-bytes+
   #:+default-max-body-chars+
   #:+default-timeout-ms+
   #:+default-max-redirects+
   #:+max-node-timer-delay-ms+
   ;; the plugin's configuration
   #:+config-schema+
   #:validate-config
   ;; the package-private configuration condition
   #:web-fetch-config-error
   #:web-fetch-config-error-message
   ;; the network-free URL and content-type policy
   #:+web-fetch-max-url-length+
   #:fetch-url
   #:fetch-url-p
   #:fetch-url-scheme
   #:fetch-url-hostname
   #:fetch-url-port
   #:fetch-url-username
   #:fetch-url-password
   #:fetch-url-path
   #:fetch-url-href
   #:parse-fetch-url
   #:validate-fetch-url
   #:classify-content-type
   #:parse-charset
   #:charset-encoding
   ;; the public-address policy
   #:public-address
   #:make-public-address
   #:public-address-p
   #:public-address-address
   #:public-address-family
   #:is-public-ip-address
   #:is-non-public-ip-literal
   #:resolve-public-addresses
   #:system-resolver))