(defsystem "eikonal.harness.util.plugin-market-index"
  :description "Common Lisp port of the plugin market index format-1 validator"
  :long-description
  "Port of @deepseek-ai/dsh-plugin-market-index from TypeScript to Common Lisp.

INDEX.LISP is the format-1 validator: the closed shapes of an index, plugin, and
version; localized text; the declared-id rules for categories, labels, and sort
keys; package and repository names; the npm and git sources; engines; the inline
and relative icon rules; the descending SemVer order; and the install arguments one
exact version needs.

Known gap: `engines.dsh' is a SemVer RANGE, and this port has no range library, so
only the `workspace:' refusal and the string rule are enforced.  See log.md.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "cl-ppcre" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.plugin-market-index/tests"))))

(defsystem "eikonal.harness.util.plugin-market-index/tests"
  :description "FiveAM test suite for the plugin market index validator"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.plugin-market-index" "eikonal.harness.util.json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.plugin-market-index/tests '#:run-tests)))
