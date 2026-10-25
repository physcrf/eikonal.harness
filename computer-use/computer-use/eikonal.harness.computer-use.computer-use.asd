(defsystem "eikonal.harness.computer-use.computer-use"
  :description "Common Lisp port of the computer-use capability registry"
  :long-description
  "Port of @deepseek-ai/dsh-computer-use: the exclusive provider registration for the
computer-use capability, its diagnostic name, and the disposer ownership rule.

Not ported: the drivers and tools that register through it.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.computer-use.computer-use/tests"))))

(defsystem "eikonal.harness.computer-use.computer-use/tests"
  :description "FiveAM test suite for the computer-use registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.computer-use.computer-use" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.computer-use.computer-use/tests '#:run-tests)))
