;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.tool-worktree/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.experimental.tool-worktree
                #:+create-worktree-description+
                #:make-create-worktree-tool
                #:create-worktree-tool
                #:create-worktree-output)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:export #:run-tests #:tool-worktree-suite))
