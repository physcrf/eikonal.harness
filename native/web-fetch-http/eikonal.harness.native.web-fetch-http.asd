(defsystem "eikonal.harness.native.web-fetch-http"
  :description "The anonymous public HTTP(S) fetch provider as a native service"
  :long-description
  "P3 migration of web/web-fetch-http.  The URL and content-type policy, the
provider's capped read, and its defaults are unchanged; the provider is still an
anonymous public HTTP(S) fetcher that refuses a non-public destination only
through the transport's own bounds, sends no credentials, and answers a non-2xx
response as a result.

The plugin tail becomes a native service: the registration context, the web seam
instance, the HTTP transport capability, and the row's configuration are
constructor arguments, ACTIVATE validates the limits, builds the provider,
registers it with the seam, and keeps the registration's disposer, and
DEACTIVATE withdraws it in reverse.  The provider itself stays a
WEB-FETCH-PROVIDER subclass, so the seam's protocol functions are unchanged and a
consumer keeps importing exactly what it imported before.

The components load in the order PACKAGE, ERRORS, POLICY, PROVIDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.web"
               "eikonal.harness.util.http"
               "eikonal.harness.util.timeout"
               "babel"
               "sb-bsd-sockets")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "policy")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.web-fetch-http/tests"))))

(defsystem "eikonal.harness.native.web-fetch-http/tests"
  :description "FiveAM suite for the native public HTTP(S) fetch provider"
  :depends-on ("eikonal.harness.test-support.web-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web-fetch-http"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.web"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web-fetch-http/tests '#:run-tests)))
