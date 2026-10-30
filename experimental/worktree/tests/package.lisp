;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.worktree/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.experimental.worktree
                #:resolve-worktree-config
                #:worktree-config-directory
                #:worktree-config-name-prefix
                #:relative-path-p
                #:resolve-worktree-spec
                #:generated-worktree-name
                #:worktree-spec-branch
                #:worktree-spec-revision
                #:git-invocation
                #:git-filter-drivers
                #:filter-driver-overrides
                #:+git-selector-variables+
                #:worktree-error)
  (:export #:run-tests #:worktree-suite))
