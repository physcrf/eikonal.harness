;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.worktree
  (:use #:cl)
  (:import-from #:eikonal.harness.util.crypto
                #:octets-to-hex
                #:random-octets
                #:random-uuid)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:+default-worktree-directory+
   #:+default-name-prefix+
   #:+default-timeout-ms+
   #:+default-grace-ms+
   #:+default-max-output-bytes+
   #:+max-timer-delay-ms+
   #:worktree-config
   #:make-worktree-config
   #:resolve-worktree-config
   #:relative-path-p
   #:resolve-worktree-spec
   #:generated-worktree-name
   #:worktree-spec-branch
   #:worktree-spec-revision
   #:+git-selector-variables+
   #:git-invocation
   #:filter-driver-overrides
   #:git-filter-drivers
   #:worktree-error))
