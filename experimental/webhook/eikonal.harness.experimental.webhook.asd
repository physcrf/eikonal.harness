(defsystem "eikonal.harness.experimental.webhook"
  :description "Common Lisp port of the webhook rule runtime"
  :long-description
  "Port of @deepseek-ai/dsh-experimental-webhook from TypeScript to Common Lisp.

RUNTIME.LISP validates and snapshots one delivery, registers rules as effects with a
memoized teardown, dispatches by provider kind, and contains each invocation's
failure.  Session creation is a caller-supplied function, so this package depends
on nothing the port has not ported.

Not ported yet: `webhook-github`'s adapter and the Workspace-backed Session
creation.  See log.md.

Components load in the order PACKAGE, RUNTIME."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.webhook/tests"))))

(defsystem "eikonal.harness.experimental.webhook/tests"
  :description "FiveAM test suite for the webhook runtime port"
  :depends-on ("eikonal.harness.experimental.webhook" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.webhook/tests '#:run-tests)))
