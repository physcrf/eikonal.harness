;;;; package.lisp --- package definition for the minimal profile's tree
;;;;
;;;; The minimal profile is the tree plus the configuration its rows are built
;;;; from, mounted into EIKONAL.HARNESS.NATIVE.HOST's context.  It is deliberately
;;;; free of any process host: no socket, no terminal, and no SBCL POSIX layer.
;;;; A caller that wants to serve the profile from a process supplies its own
;;;; entry.

(defpackage #:eikonal.harness.boot.minimal
  (:use #:cl)
  ;; The native host is the container this profile mounts into: CONFIG.LISP
  ;; creates the root, mounts the written tree, runs the startup audit, and
  ;; disposes the result.
  (:import-from #:eikonal.harness.util.debug-policy
                #:install-debug-policy)
  (:import-from #:eikonal.harness.native.config
                #:defconfig
                #:config-type-error
                #:config-schema-fields
                #:config-field-name
                #:config-option)
  (:import-from #:eikonal.harness.native.host
                #:make-host-context
                #:mount-tree
                #:audit-startup-entries
                #:+required-startup-entry-ids+
                #:dispose-context
                #:defharness
                #:+log-error+
                #:+log-info+
                #:+log-warn+
                #:+log-debug+)
  (:import-from #:eikonal.harness.native.metrics
                #:attach-session-metrics)
  (:export
   ;; config.lisp
   #:+bin-name+
   #:resolve-config
   #:boot-tree
   #:dispose-tree
   ;; tree.lisp
   #:tree-rows
   #:write-tree-file
   #:read-tree-file
   ;; errors.lisp
   #:minimal-profile-error
   #:minimal-profile-error-code
   #:driver-config-error
   #:driver-config-error-name))
