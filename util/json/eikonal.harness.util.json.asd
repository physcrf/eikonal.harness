(defsystem "eikonal.harness.util.json"
  :description "Common Lisp JSON reading and writing over the harness value model"
  :long-description
  "The JSON reader and writer every provider-wire package in this port needs.

The original has no such module, because `JSON.parse` and `JSON.stringify` are
part of its runtime.  This port had neither: EIKONAL.HARNESS.UTIL.VALUES decides whether a
value survives a JSON round trip and copies it, and nothing could produce or
consume the text.  The model here is that same one, so an object is a plist, an
array is a general vector, null is NIL, and true is T.

Two values JSON has and the plist model had no room for are named here.  JSON
false is :FALSE, and the empty object is +EMPTY-OBJECT+, because the empty plist
is NIL and NIL is null.  Both are keywords, so both remain values EIKONAL.HARNESS.UTIL.VALUES
admits; see src/json.lisp for why each has to be distinguishable.

JSON-PARSE answers the value a document denotes.  JSON-STRINGIFY answers the
document a value denotes.  JSON-OBJECT-FIELD reads one entry of a wire object,
whose keys are strings and therefore unreadable by GETF.

The reading is COM.INUOE.JZON's; this system owns the value model, which is not
jzon's own, and the writing, whose escape set a caller depends on.  See the
source file header for the places jzon's reading and the original's runtime
differ, and for why the reader drives jzon's streaming parser rather than
`parse'."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("com.inuoe.jzon" "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "values-package")
                             (:file "values-errors")
                             (:file "values")
                             (:file "package")
                             (:file "json"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.json/tests"))))

(defsystem "eikonal.harness.util.json/tests"
  :description "FiveAM test suite for the harness JSON Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.json" "eikonal.harness.util.json" "fiveam" "cl-quickcheck")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "json")
                             (:file "properties")
                             (:file "values-test-package")
                             (:file "values-test-suite")
                             (:file "values-test-cases"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.json/tests '#:run-tests)))
