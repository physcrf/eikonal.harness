(defsystem "schemastery"
  :description "Common Lisp port of Schemastery, the type driven schema validator"
  :long-description
  "Port of Schemastery 3.18.2 from TypeScript to Common Lisp.

A schema is a callable CLOS instance, standing in for the original's callable
object, and it plays the same role for Cordis: (schema-validate schema config)
is the Standard Schema seam a plugin's config slot expects.

Configuration data is a plist and an array is a vector, matching what Cordis
already passes around.  Type names are keywords."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cosmokit" "cl-ppcre" "closer-mop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "schema")
                             (:file "types")
                             (:file "convert"))))
  :in-order-to ((test-op (test-op "schemastery/tests"))))

(defsystem "schemastery/tests"
  :description "FiveAM test suite for the Schemastery Common Lisp port"
  :depends-on ("schemastery" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "types")
                             (:file "structure"))))
  :perform (test-op (operation component)
             (symbol-call '#:schemastery/tests '#:run-tests)))
