(defsystem "dsh.deliverables.tool-present"
  :description "Common Lisp port of the harness present delivery tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-present from TypeScript to Common Lisp.

Registers the model-facing `present' tool, which declares existing filesystem
files as final deliverables in their owning Session. A declared file's contents
are never read or copied: the delivery carries the path and an optional
description, and the delivery is appended to the Session log as a
`deliverables/presented' event only after the tool result has committed
successfully.

See src/index.lisp for the deviations, chief among them the type-only
`types.ts' folded into this module, the synchronous execution standing in for
the original's promises, and the `FsError' mapped onto DSH.FS.FS's FS-ERROR.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.llm.llm"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.fs.fs"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.session.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.deliverables.tool-present/tests"))))

(defsystem "dsh.deliverables.tool-present/tests"
  :description "FiveAM test suite for the present delivery tool port"
  :depends-on ("dsh.deliverables.tool-present"
               "cordis"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.fs.fs"
               "dsh.fs.fs-local"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.core.scope"
               "dsh.session.session-projection"
               "dsh.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.deliverables.tool-present/tests '#:run-tests)))
