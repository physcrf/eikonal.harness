;;;; package.lisp --- package definition for the minimal profile's tree
;;;;
;;;; The minimal profile is the tree plus the configuration its rows are built
;;;; from, mounted into EIKONAL.HARNESS.NATIVE.HOST's context.  It is deliberately
;;;; free of the process host: no socket, no terminal, and no SBCL POSIX layer.
;;;; A host that wants to serve the profile over a socket or a terminal loads
;;;; BOOT/MINIMAL-DRIVER, which depends on this system.

(defpackage #:eikonal.harness.boot.minimal
  (:use #:cl)
  ;; The native host is the container this profile mounts into: CONFIG.LISP
  ;; creates the root, mounts the written tree, runs the startup audit, and
  ;; disposes the result.
  (:import-from #:eikonal.harness.native.host
                #:make-host-context
                #:mount-tree
                #:audit-startup-entries
                #:+required-startup-entry-ids+
                #:dispose-context)
  (:import-from #:eikonal.harness.native.cordis-bridge
                #:install-cordis-bridge)
  (:export
   ;; config.lisp
   #:+bin-name+
   #:resolve-config
   #:boot-tree
   #:dispose-tree
   ;; tree.lisp
   #:tree-rows
   #:write-tree-file
   ;; errors.lisp
   #:minimal-profile-error
   #:minimal-profile-error-code
   #:driver-config-error
   #:driver-config-error-name))
