(defsystem "eikonal.harness.skill.tool-workspace-dependencies"
  :description "Common Lisp port of the primary runtime manifest and dependency paths"
  :long-description
  "Port of @deepseek-ai/dsh-tool-workspace-dependencies from TypeScript to Common Lisp.

RUNTIME.LISP is ported: `runtime.json' validation and legacy component
normalization (platform, architecture, component versions, the payload digest,
one Python distribution map with normalized names, and the legacy numpy/pandas
consistency rule), plus the platform-specific interpreter and library paths a
workspace needs.

Not ported yet: the copy/alias inspection and the model-facing tool itself, which
need symlink and recursive-copy primitives.  See log.md.

Components load in the order PACKAGE, RUNTIME."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime"))))
  :in-order-to ((test-op (test-op "eikonal.harness.skill.tool-workspace-dependencies/tests"))))

(defsystem "eikonal.harness.skill.tool-workspace-dependencies/tests"
  :description "FiveAM test suite for the runtime manifest and paths"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.skill.tool-workspace-dependencies" "eikonal.harness.util.json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.skill.tool-workspace-dependencies/tests '#:run-tests)))
