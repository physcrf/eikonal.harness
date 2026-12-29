;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `index.ts' registers the provider, `provider.ts' carries the
;;;; provider class and the capped read, and `policy.ts' the network-free URL and
;;;; content-type policy.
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
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  HOST stays qualified in
;;;; the source files, as the sibling native packages keep it, so the framework's
;;;; shadowed names never reach this namespace; the schema operators are
;;;; imported from EIKONAL.HARNESS.NATIVE.CONFIG, which owns them now.

(defpackage #:eikonal.harness.native.web-fetch-http
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:defconfig)
  (:import-from #:eikonal.harness.native.web
                #:+web-service-name+
                #:web-fetch-provider
                #:web-fetch-provider-available-p
                #:web-fetch-provider-fetch
                #:web-error
                #:make-web-fetch-result
                #:make-web-fetch-html
                #:make-web-fetch-text
                #:web-fetch-request-url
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
   ;; the native service
   #:web-fetch-http-service
   #:make-web-fetch-http-service
   #:web-fetch-http-service-context
   #:web-fetch-http-service-web
   #:web-fetch-http-service-fetch
   #:web-fetch-http-service-configuration
   #:web-fetch-http-service-provider
   #:register-web-fetch-http
   ;; the seam's dependency spelling, for a composition row
   #:+web-fetch-http-inject+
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
   ;; the service's configuration
   #:web-fetch-http-config
   #:make-web-fetch-http-config
   #:web-fetch-http-config-max-response-bytes
   #:web-fetch-http-config-max-body-chars
   #:web-fetch-http-config-timeout-ms
   #:web-fetch-http-config-max-redirects
   #:web-fetch-http-config-user-agent
   #:web-fetch-http-config-block-private-addresses
   #:web-fetch-http-config-resolve-addresses
   #:web-fetch-http-config-fetch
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
   #:non-public-destination-p
   #:address-literal-p
   #:non-public-address-p
   #:fetch-url-href
   #:parse-fetch-url
   #:validate-fetch-url
   #:classify-content-type
   #:parse-charset
   #:charset-encoding
   ;; the default bounded resolver
   #:resolve-host-addresses
   #:+default-resolver-timeout-seconds+
   #:+max-resolved-addresses+))
