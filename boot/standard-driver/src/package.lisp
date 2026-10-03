;;;; package.lisp --- package definition
;;;;
;;;; The driver names plugins by the registry name each one registers, so it
;;;; depends on the app boot layer (which mounts a data file) and on the home
;;;; paths and crypto utilities its configuration needs.

(defpackage #:dsh.boot.standard-driver
  (:use #:cl)
  (:import-from #:dsh.util.home-paths
                #:resolve-dsh-home
                #:join-path)
  (:export
   ;; the tree
   #:host-rows
   #:agent-rows
   #:tree-rows
   #:flatten-rows
   #:tree-row-count
   #:+omitted-host-rows+
   #:+omitted-agent-rows+
   #:+host-face-ids+
   #:+agent-face-ids+
   #:+plan-mode-section+
   ;; the deployment
   #:+bin-name+
   #:resolve-config
   #:write-tree-file
   #:boot-tree
   #:dispose-tree
   #:audit-tree
   ;; the entry points
   #:start
   #:stop
   #:main))
