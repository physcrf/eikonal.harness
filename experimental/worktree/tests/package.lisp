;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.worktree/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:import-from #:dsh.experimental.worktree
                #:resolve-worktree-config
                #:worktree-config-directory
                #:worktree-config-name-prefix
                #:relative-path-p
                #:resolve-worktree-spec
                #:worktree-spec-branch
                #:worktree-spec-revision
                #:git-invocation
                #:git-filter-drivers
                #:filter-driver-overrides
                #:+git-selector-variables+
                #:worktree-error)
  (:export #:run-tests #:worktree-suite))
