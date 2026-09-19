(defsystem "cosmokit"
  :description "Common Lisp port of the Cosmokit utilities Schemastery reads"
  :long-description
  "Port of the parts of Cosmokit that Schemastery depends on: the binary
helpers, plus the object, cloning and equality utilities.

The array, string and time modules are deferred until a caller needs them.
Cosmokit has no dependencies upstream, and this system keeps that property."
  :version "0.1.0"
  :license "MIT"
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "misc")
                             (:file "types"))))
  :in-order-to ((test-op (test-op "cosmokit/tests"))))

(defsystem "cosmokit/tests"
  :description "FiveAM test suite for the Cosmokit Common Lisp port"
  :depends-on ("cosmokit" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "misc")
                             (:file "types"))))
  :perform (test-op (operation component)
             (symbol-call '#:cosmokit/tests '#:run-tests)))