;;;; package.lisp --- package definition
;;;;
;;;; SBCL's POSIX layer and its MD5 contrib are loaded here rather than assumed.
;;;; The port needs POSIX for the exclusive owner-only write, the permission bits,
;;;; and the mtime the sweep compares, none of which the standard offers; the
;;;; session directory's digest is MD5 for the reason STORE.LISP records.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The spill seam stays the
;;;; vocabulary for the locator and the save request, and SAVE-TEXT is the generic
;;;; this backend implements; the seam's abstract SPILL-STORE class is a plain
;;;; native service too, but this backend implements the generic directly rather
;;;; than subclassing it.  The row's configuration and the host's warning sink
;;;; arrive as constructor arguments, so no body resolves a service through
;;;; `cordis:context-get'.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix)
  (require :sb-md5))

(defpackage #:eikonal.harness.native.spill-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-natural
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.spill
                #:spill-locator
                #:save-text
                #:save-text-spill-owner
                #:save-text-spill-suggested-name
                #:save-text-spill-content
                #:spill-owner-session-id)
  (:export
   ;; the native service
   #:local-spill-store
   #:make-local-spill-store
   #:local-spill-store-configuration
   #:local-spill-store-warn
   #:local-spill-store-root
   #:local-spill-store-cleanup-period-days
   #:local-spill-store-disposers
   #:local-spill-store-gather-roots
   #:local-spill-store-default-roots-base
   ;; its configuration
   #:+config-schema+
   #:validate-config
   #:resolve-configuration
   ;; storage mechanics
   #:+default-root-prefix+
   #:encode-segment
   #:session-dir
   #:save-text-file
   #:private-root
   #:is-errno
   #:unix-now
   ;; the sweep
   #:make-sweep-root
   #:sweep-root-path
   #:sweep-root-prune-when-empty
   #:sweep-spill-roots
   #:discover-default-roots
   #:gather-sweep-roots))
