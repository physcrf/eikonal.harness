;;;; package.lisp --- package definition for the minimal profile's tree
;;;;
;;;; The minimal profile is the tree plus the configuration its rows are built
;;;; from.  It is deliberately host-free: no socket, no terminal, and no
;;;; SBCL POSIX layer.  A host that wants to serve the profile over a socket or a
;;;; terminal loads BOOT/MINIMAL-DRIVER, which depends on this system.

(defpackage #:eikonal.harness.boot.minimal
  (:use #:cl)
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
