(defsystem "eikonal.harness.deliverables.tool-present"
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
the original's promises, and the `FsError' mapped onto EIKONAL.HARNESS.FS.FS's FS-ERROR.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.fs.fs"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.session.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.deliverables.tool-present/tests"))))

(defsystem "eikonal.harness.deliverables.tool-present/tests"
  :description "FiveAM test suite for the present delivery tool port"
  :depends-on ("eikonal.harness.deliverables.tool-present"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.deliverables.tool-present/tests '#:run-tests)))
