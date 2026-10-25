(defsystem "eikonal.harness.experimental.client-ui-cot-translation"
  :description "Common Lisp port of the reasoning-translation preferences"
  :long-description
  "Port of @deepseek-ai/dsh-client-ui-cot-translation's accepted preferences and request
selection: the provider list, the language grammar, the defaults, and the failure pair.

Not ported: the Remote controller, the translator service, and the browser page.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cl-ppcre" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.client-ui-cot-translation/tests"))))

(defsystem "eikonal.harness.experimental.client-ui-cot-translation/tests"
  :description "FiveAM test suite for the reasoning-translation port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.client-ui-cot-translation" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.client-ui-cot-translation/tests '#:run-tests)))
