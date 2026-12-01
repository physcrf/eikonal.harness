(defsystem "eikonal.harness.credentials.deepseek-account"
  :description "Common Lisp port of the DeepSeek account sign-in attempt state machine"
  :long-description
  "Port of @deepseek-ai/dsh-deepseek-account's attempt vocabulary and the transitions
@deepseek-ai/dsh-deepseek-account-platform applies to it.

ATTEMPT.LISP states the phases, which of them still hold the provider, what a start
does, and what a cancellation may abort.

Not ported: the authorization session, the token exchange, and the credential commit.

Components load in the order PACKAGE, ATTEMPT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "attempt"))))
  :in-order-to ((test-op (test-op "eikonal.harness.credentials.deepseek-account/tests"))))

(defsystem "eikonal.harness.credentials.deepseek-account/tests"
  :description "FiveAM test suite for the account attempt state machine"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.credentials.deepseek-account" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.credentials.deepseek-account/tests '#:run-tests)))
