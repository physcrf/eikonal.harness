;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.tool-worktree/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.tool-worktree
                #:+create-worktree-description+
                #:make-create-worktree-tool
                #:create-worktree-tool
                #:create-worktree-output)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests #:tool-worktree-suite))
