(defsystem "eikonal.harness.api.account-controller"
  :description "Common Lisp port of the account controller's decisions"
  :long-description
  "Port of @deepseek-ai/dsh-api-account-controller's and dsh-deepseek-account's decision
half: which agents run account work, what a sign-out cancels, and the credential-expiry
notification counter a stream serves.

Not ported: the Remote namespace plumbing and the account service itself.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.api.account-controller/tests"))))

(defsystem "eikonal.harness.api.account-controller/tests"
  :description "FiveAM test suite for the account controller port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.api.account-controller" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.api.account-controller/tests '#:run-tests)))
