(defsystem "eikonal.harness.util.closed-set"
  :description "Closed sets with an exhaustive dispatcher"
  :long-description
  "A set's membership predicate, plus a dispatcher that refuses to compile when a member has no
clause and signals on a value outside the set — the two things a type checker would give a closed
union, for the call sites that want them.

Components load in the order PACKAGE, CLOSED-SET."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "closed-set"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.closed-set/tests"))))

(defsystem "eikonal.harness.util.closed-set/tests"
  :description "FiveAM test suite for the closed-set dispatcher"
  :depends-on ("eikonal.harness.util.closed-set" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.closed-set/tests '#:run-tests)))
