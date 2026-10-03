(defsystem "dsh.todo.tool-todo"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.session.session-projection"
               "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.todo.tool-todo/tests"))))

(defsystem "dsh.todo.tool-todo/tests"
  :description "FiveAM test suite for the model-facing todo tool port"
  :depends-on ("dsh.todo.tool-todo"
               "cordis"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.session.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.todo.tool-todo/tests '#:run-tests)))
