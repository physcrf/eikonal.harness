(defsystem "eikonal.harness.llm.llm-deepseek"
  :description "Common Lisp port of the DeepSeek LLM adapter"
  :long-description
  "Port of @deepseek-ai/dsh-llm-deepseek from TypeScript to Common Lisp.

The DeepSeek provider for the harness LLM service: two wire protocols, chat
completions and Messages, over one shared catalog, credential reference, and
Files API policy.  CONFIG.LISP resolves one configuration generation into the
connection facts every operation re-reads; MODEL-INFO.LISP answers capability;
REQUEST-PRICING.LISP and IMAGE-TOKENS.LISP price request images with the
provider's published calculator; the two protocol trees serialize a request and
translate a response into the harness stream protocol; and the Files layer
uploads, reuses, and reclaims request images.

Two mechanisms the original takes from its platform are seams here.  HTTP.LISP
declares the transport a host supplies, because there is no global `fetch`; and
SSE.LISP frames server-sent events, which `eventsource-parser` did upstream.
Two packages this port does not have are reached by value rather than by
dependency: the attachment store is an opaque value behind a caller-supplied
bridge, and the request-projection geometry DSH-ATTACHMENT owns lives in
REQUEST-PROJECTION.LISP until that package lands.

INDEX.LISP is the original's `index.ts`, the Cordis plugin: it reads whichever
configuration generation is authoritative — the composition entry, or the
settings section a user committed over it — registers the one provider route,
and hands the adapter the per-request credential, identity, attachment, and
extension hooks.  Its three services are separate systems here, which is why
this system depends on EIKONAL.HARNESS.SETTINGS.SETTINGS, EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS, and
EIKONAL.HARNESS.IDENTITY.ANONYMOUS-USER-ID."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto"
               "eikonal.harness.util.http"
               "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths"
               "eikonal.harness.util.launch-environment" "eikonal.harness.llm.llm"
               "eikonal.harness.llm.deepseek-llm-api-extensions" "eikonal.harness.native.settings"
               "eikonal.harness.credentials.credentials" "eikonal.harness.identity.anonymous-user-id"
               "cosmokit" "schemastery" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "http")
                             (:file "sse")
                             (:file "common-constants")
                             (:file "common-types")
                             (:file "request-projection")
                             (:file "image-tokens")
                             (:file "request-pricing")
                             (:file "config")
                             (:file "model-info")
                             (:file "upload-index")
                             (:file "files-api")
                             (:file "file-store")
                             (:file "request-files")
                             (:file "request-extensions")
                             (:file "chat-types")
                             (:file "chat-serialize")
                             (:file "chat-translate")
                             (:file "chat-adapter")
                             (:file "messages-replay")
                             (:file "messages-transport")
                             (:file "messages-serialize")
                             (:file "messages-translate")
                             (:file "messages-images")
                             (:file "messages-adapter")
                             (:file "adapter")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.llm-deepseek/tests"))))

(defsystem "eikonal.harness.llm.llm-deepseek/tests"
  :description "FiveAM test suite for the DeepSeek LLM adapter Common Lisp port"
  :depends-on ("eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.llm.llm-deepseek" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "http")
                             (:file "config")
                             (:file "images")
                             (:file "files")
                             (:file "wire")
                             (:file "adapter")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.llm-deepseek/tests '#:run-tests)))
