(defsystem "eikonal.harness.deliverables.workspace-changes"
  :description "Common Lisp port of the workspace-changes numstat parser and paths"
  :long-description
  "Port of @deepseek-ai/dsh-workspace-changes's provider-independent half: parsing
`git diff-tree --numstat -z', the slash-separated display path, and path containment.

Not ported (yet): the git subprocess runner, the whole-file captures, the recorder, and the
Host service.

Components load in the order PACKAGE, NUMSTAT, PATHS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "numstat")
                             (:file "paths"))))
  :in-order-to ((test-op (test-op "eikonal.harness.deliverables.workspace-changes/tests"))))

(defsystem "eikonal.harness.deliverables.workspace-changes/tests"
  :description "FiveAM test suite for the workspace-changes numstat parser"
  :depends-on ("eikonal.harness.deliverables.workspace-changes" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.deliverables.workspace-changes/tests '#:run-tests)))
