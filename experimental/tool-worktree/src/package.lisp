;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.tool-worktree
  (:use #:cl)
  (:import-from #:dsh.core.tools
                #:define-tool)
  (:import-from #:dsh.util.json
                #:json-object-field
                #:json-stringify)
  (:export
   #:+create-worktree-description+
   #:make-create-worktree-tool
   #:create-worktree-tool
   #:create-worktree-output))
