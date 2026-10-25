(defsystem "eikonal.harness.experimental.tool-worktree"
  :description "Common Lisp port of the create_worktree model tool"
  :long-description
  "Port of @deepseek-ai/dsh-experimental-tool-worktree from TypeScript to Common Lisp.

TOOL.LISP is the tool definition: name, description, the two optional parameters, the
four required output members, the JSON render, and the execute path that hands the
request to a supplied creation function.

Not ported yet: registering the tool on the registry and the worktree service it
calls.  See log.md.

Components load in the order PACKAGE, TOOL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.core.tools" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "tool"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.tool-worktree/tests"))))

(defsystem "eikonal.harness.experimental.tool-worktree/tests"
  :description "FiveAM test suite for the create_worktree tool port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.tool-worktree" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.tool-worktree/tests '#:run-tests)))
