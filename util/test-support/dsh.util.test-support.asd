(defsystem "dsh.util.test-support"
  :description "Shared FiveAM helpers for the port's test suites"
  :long-description
  "Port-only: refusal and condition catching, UTF-8 octets, and the suite-runner epilogue, so every
suite reports failures the same way and a new suite does not start from a copy.

Components load in the order PACKAGE, SUPPORT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "fiveam")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "support"))))
  :in-order-to ((test-op (test-op "dsh.util.test-support/tests"))))

(defsystem "dsh.util.test-support/tests"
  :description "FiveAM test suite for the shared test helpers"
  :depends-on ("dsh.util.test-support" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.util.test-support/tests '#:run-tests)))
