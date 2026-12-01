(defsystem "eikonal.harness.core.agent-default-model"
  :description "Common Lisp port of the harness default agent model selection"
  :long-description
  "Port of @deepseek-ai/dsh-agent-default-model from TypeScript to Common Lisp.

The default model selection shared by Agent entry points: a composition entry that
remains usable with no settings provider, layered under a settings section read
live once one is mounted, and falling back to the entry when that provider
detaches.  The selection it hands back is the plist EIKONAL.HARNESS.CORE.AGENT's own
constructor builds."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.settings"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.agent-default-model/tests"))))

(defsystem "eikonal.harness.core.agent-default-model/tests"
  :description "FiveAM test suite for the default agent model selection port"
  :depends-on ("eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.agent-default-model"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.settings"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "default-model"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.agent-default-model/tests '#:run-tests)))
