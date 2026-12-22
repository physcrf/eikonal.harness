(defsystem "eikonal.harness.native.llm-deepseek"
  :description "The DeepSeek LLM provider as a native service"
  :long-description
  "Port of llm/llm-deepseek.  The two wire protocols (chat completions
and Messages), the shared catalog, the credential reference, the Files API
policy, the request-image pricing, the transport seam, and the SSE framing are
unchanged; the provider still registers one route into the `llm' seam through
LLM-REGISTER-ADAPTER, so every LLM consumer keeps resolving exactly what it
resolved before.

The plugin tail becomes LLM-DEEPSEEK-SERVICE.  The registration context, the
row's configuration, the transport capability, and the optional settings,
credentials, extension-registry, attachment-store, and filesystem instances are
constructor arguments, so no body resolves a service through
a context lookup.  ACTIVATE builds the adapter over the per-request
resolution hooks, declares the configurable-provider directory, registers the
route, installs the settings section when a settings instance was supplied,
keeps every disposer, and DEACTIVATE runs them in reverse.

The settings section still belongs to an injection context, as it did upstream:
the service installs it on a child context watching `settings', so losing the
settings provider falls back to the composition entry while the route keeps
serving, and disposing the adapter tears the section down with it.

The components load in the same order as the source: PACKAGE, ERRORS, HTTP,
SSE, COMMON-CONSTANTS, COMMON-TYPES, REQUEST-PROJECTION, IMAGE-TOKENS,
REQUEST-PRICING, CONFIG, MODEL-INFO, UPLOAD-INDEX, FILES-API, FILE-STORE,
REQUEST-FILES, REQUEST-EXTENSIONS, CHAT-TYPES, CHAT-SERIALIZE, CHAT-TRANSLATE,
CHAT-ADAPTER, MESSAGES-REPLAY, MESSAGES-TRANSPORT, MESSAGES-SERIALIZE,
MESSAGES-TRANSLATE, MESSAGES-IMAGES, MESSAGES-ADAPTER, ADAPTER, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on (
               "alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "cl-ppcre"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.credentials"
               "eikonal.harness.native.session"
               "eikonal.harness.native.credentials"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.http"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.launch-environment")
  :serial t
  :components ((:module "src"
                :serial t
                :components (;; merged from native/deepseek-llm-api-extensions
                             ;; (RH3.4): its package must exist before this
                             ;; system's PACKAGE imports from it.
                             (:file "api-extensions-package")
                             (:file "api-extensions-errors")
                             (:file "api-extensions-api-extensions")
                             (:file "package")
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
                             (:file "index")
                             ;; merged from native/session-log-deepseek (RH3.4):
                             ;; the provider's session-log backend.
                             (:file "session-log-deepseek-package")
                             (:file "session-log-deepseek-errors")
                             (:file "session-log-deepseek-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.llm-deepseek/tests"))))

(defsystem "eikonal.harness.native.llm-deepseek/tests"
  :description "FiveAM suite for the native DeepSeek LLM provider"
  :depends-on (
               "eikonal.harness.test-support" "eikonal.harness.native.llm-deepseek"

               "eikonal.harness.native.settings"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.credentials"
               "eikonal.harness.native.credentials"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.http"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.native.host"
               "fiveam")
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
                             (:file "messages-images")
                             (:file "adapter")
                             (:file "index")
)))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.llm-deepseek/tests '#:run-tests)))

(defsystem "eikonal.harness.native.llm-deepseek/api-extensions.tests"
  :description "FiveAM suite for the DeepSeek request-field registry merged into llm-deepseek"
  :depends-on ("eikonal.harness.native.llm-deepseek"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "api-extensions-package")
                             (:file "api-extensions-suite")
                             (:file "api-extensions-registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.deepseek-llm-api-extensions/tests
                          '#:run-tests)))

(defsystem "eikonal.harness.native.llm-deepseek/session-log-deepseek.tests"
  :description "FiveAM suite for the DeepSeek session log merged into llm-deepseek"
  :depends-on ("eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.session"
               "eikonal.harness.native.host"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "session-log-deepseek-package")
                             (:file "session-log-deepseek-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-log-deepseek/tests
                          '#:run-tests)))
