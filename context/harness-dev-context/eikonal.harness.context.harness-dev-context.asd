(defsystem "eikonal.harness.context.harness-dev-context"
  :description "Common Lisp port of the harness development context"
  :long-description
  "Port of @deepseek-ai/dsh-harness-dev-context from TypeScript to Common Lisp.

DEV-CONTEXT.LISP is ported: the path- and URL-free prompt sections' texts, the two
frozen value-bearing paragraphs earlier releases embedded their values into, the
single-line paragraph extraction, and the projection fold that keeps the paragraphs
a Session admitted.

Not ported yet: registering the sections and the projection with the prompt and
projection services, which the composing plugin owns.  See log.md.

Components load in the order PACKAGE, DEV-CONTEXT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "dev-context"))))
  :in-order-to ((test-op (test-op "eikonal.harness.context.harness-dev-context/tests"))))

(defsystem "eikonal.harness.context.harness-dev-context/tests"
  :description "FiveAM test suite for the harness development context"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.context.harness-dev-context" "eikonal.harness.util.json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.context.harness-dev-context/tests '#:run-tests)))
