(defsystem "eikonal.harness.todo.tool-todo"
  :description "Common Lisp port of the harness model-facing todo tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-todo from TypeScript to Common Lisp.

The model-facing `todo_write' tool (whole-list replacement) and the `todos'
session projection that folds its snapshots into the current list, cleared by the
next `turn/start'.  Each call appends a `todo/write' event to the calling agent's
session; replay is last-write-wins and UIs render from the session events.  A
non-agent caller is rejected.

`client.ts' and `types.ts' carry no runtime content and `invariant.ts' needs the
unported `dsh-invariants'; see src/index.lisp's header for each omission.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.todo.tool-todo/tests"))))

(defsystem "eikonal.harness.todo.tool-todo/tests"
  :description "FiveAM test suite for the model-facing todo tool port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.todo.tool-todo"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.session.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.todo.tool-todo/tests '#:run-tests)))
