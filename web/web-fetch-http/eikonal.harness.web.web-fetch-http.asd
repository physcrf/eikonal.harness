(defsystem "eikonal.harness.web.web-fetch-http"
  :description "Common Lisp port of the harness anonymous public HTTP(S) fetch provider"
  :long-description
  "Port of @deepseek-ai/dsh-web-fetch-http from TypeScript to Common Lisp.

Registers an anonymous public HTTP(S) provider in `ctx.web' that validates a
request URL, refuses a non-public destination, fetches through a transport
option, and returns a bounded, typed, decoded body.  No credentials are sent.

See src/provider.lisp for the deviations, chief among them the transport being a
provider option rather than a platform `fetch', the redirect being refused
rather than followed, and the caps being applied to an already-decoded body."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "eikonal.harness.web.web"
               "eikonal.harness.util.http"
               "eikonal.harness.util.timeout"
               "babel"
               "sb-bsd-sockets")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "network")
                             (:file "policy")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.web.web-fetch-http/tests"))))

(defsystem "eikonal.harness.web.web-fetch-http/tests"
  :description "FiveAM test suite for the public HTTP(S) fetch provider port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.web.web-fetch-http"
               "eikonal.harness.web.web"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.web.web-fetch-http/tests '#:run-tests)))