(defsystem "eikonal.harness.experimental.browser-use-runtime"
  :description "Common Lisp port of the MCP browser provider's configuration"
  :long-description
  "Port of @deepseek-ai/dsh-browser-use-runtime's configuration half: the fixed launch
or attach selection, its defaults, and the debugging endpoint's validation.

Not ported: mounting the MCP client, the exclusive attachment's queueing, and the tool
namespace; those are the composition over this configuration.

Components load in the order PACKAGE, CONFIG."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.browser-use-runtime/tests"))))

(defsystem "eikonal.harness.experimental.browser-use-runtime/tests"
  :description "FiveAM test suite for the browser provider configuration port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.browser-use-runtime" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.browser-use-runtime/tests '#:run-tests)))
