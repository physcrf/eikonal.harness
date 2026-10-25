(defsystem "eikonal.harness.spill.spill"
  :description "Common Lisp port of the harness spill service definition"
  :long-description
  "Port of @deepseek-ai/dsh-spill from TypeScript to Common Lisp.

The package is the vocabulary for the spill storage seam plus the abstract
service every backend subclasses.  SAVE-TEXT persists oversized text and returns
a model-facing locator with retrieval guidance; how that happens is the
backend's business.  The definition owns no retention policy (that is
eikonal.harness.util.output-retention), no tool-result replacement (that is
eikonal.harness.spill.spill-policy), and no retrieval API.

The original's interfaces are TypeScript types, which have no runtime presence;
a Common Lisp plist carries the same shape and the accessors here are what a
reader uses in place of the original's property reads.  The locator's brand is
dropped, the abstract method is a method that signals, and the service name is
the hyphenated class name rather than a string literal.  See the source file
header for each."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "spill"))))
  :in-order-to ((test-op (test-op "eikonal.harness.spill.spill/tests"))))

(defsystem "eikonal.harness.spill.spill/tests"
  :description "FiveAM test suite for the harness spill Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.spill.spill" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "spill"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.spill.spill/tests '#:run-tests)))
