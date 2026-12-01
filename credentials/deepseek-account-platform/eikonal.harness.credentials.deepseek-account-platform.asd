(defsystem "eikonal.harness.credentials.deepseek-account-platform"
  :description "Common Lisp port of the DeepSeek account platform's protocol validation"
  :long-description
  "Port of @deepseek-ai/dsh-deepseek-account-platform's validation half.

PROTOCOL.LISP judges the configured platform origin, the browser destinations Platform
may send a user to, and the deployment headers a request may carry.  PKCE.LISP is the
S256 challenge, its base64url encoding, the constant-time state comparison, and the
browser callback's shape.  DETAILS.LISP projects the profile, wallets, and bonuses.

Not ported: the PKCE flow, the token exchange, and the account details projection; those
are the composition over these validators.

Components load in the order PACKAGE, PROTOCOL, PKCE, DETAILS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cl-ppcre" "uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "protocol")
                             (:file "pkce")
                             (:file "details"))))
  :in-order-to ((test-op (test-op "eikonal.harness.credentials.deepseek-account-platform/tests"))))

(defsystem "eikonal.harness.credentials.deepseek-account-platform/tests"
  :description "FiveAM test suite for the account platform validators"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.credentials.deepseek-account-platform" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.credentials.deepseek-account-platform/tests '#:run-tests)))
