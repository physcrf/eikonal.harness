(defsystem "eikonal.harness.util.values"
  :description "Common Lisp port of the harness lossless-JSON and value helpers"
  :long-description
  "Port of @deepseek-ai/dsh-util-values from TypeScript to Common Lisp.

IS-JSON-VALUE answers whether a value survives a JSON round trip without loss,
and SNAPSHOT-JSON-VALUE answers the same question while also returning a copy
that shares no structure with the input.  Both refuse a cycle, a number with no
JSON spelling, and any container that is not a plist or a general vector.
DEEP-EQUAL-JSON compares two such values.

Most of the original's length is spent on JavaScript runtime defences that have
no counterpart here: forged and cross-realm prototypes, symbol and
non-enumerable keys, sparse-array holes, and the sign of negative zero.  What
remains is the type whitelist, cycle rejection, and the detaching copy.  The
original's DEEP-FREEZE and WEAKMAPWITHVALUES are not ported; see
src/values.lisp for why."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "values"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.values/tests"))))

(defsystem "eikonal.harness.util.values/tests"
  :description "FiveAM test suite for the harness values Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.values" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "values"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.values/tests '#:run-tests)))
