(defsystem "eikonal.harness.experimental.worktree"
  :description "Common Lisp port of the Git worktree service's creation facts"
  :long-description
  "Port of @deepseek-ai/dsh-experimental-worktree from TypeScript to Common Lisp.

INDEX.LISP validates the service configuration, resolves the branch and revision a
request asks for, builds each Git invocation, and computes the filter-driver
overrides a checkout disables without touching Git config.

Not ported yet: the service itself, which injects the working-directory, filesystem,
subprocess, and sandbox providers this port does not all expose.  See log.md.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.crypto" "eikonal.harness.util.json" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.worktree/tests"))))

(defsystem "eikonal.harness.experimental.worktree/tests"
  :description "FiveAM test suite for the worktree facts port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.worktree" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.worktree/tests '#:run-tests)))
