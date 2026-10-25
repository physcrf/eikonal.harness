(defsystem "eikonal.harness.experimental.webhook-github"
  :description "Common Lisp port of the signed GitHub webhook adapter"
  :long-description
  "Port of @deepseek-ai/dsh-experimental-webhook-github from TypeScript to Common
Lisp.

BODY.LISP is the bounded raw body intake and its HTTP refusal; HANDLER.LISP is the
header, content-type, signature, payload, and delivery steps one request performs
after them.

Not ported yet: the exact-route registration on a WebServer and the credential
resolution, neither of which this port exposes yet.  See log.md.

Components load in the order PACKAGE, BODY, HANDLER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.crypto" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "body")
                             (:file "handler"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.webhook-github/tests"))))

(defsystem "eikonal.harness.experimental.webhook-github/tests"
  :description "FiveAM test suite for the GitHub webhook adapter port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.webhook-github" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.webhook-github/tests '#:run-tests)))
