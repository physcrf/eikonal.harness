;;;; package.lisp --- package definition
;;;;
;;;; SBCL's POSIX layer and its MD5 contrib are loaded here rather than assumed.
;;;; The port needs POSIX for the exclusive owner-only write, the permission bits,
;;;; and the mtime the sweep compares, none of which the standard offers; the
;;;; session directory's digest is MD5 for the reason STORE.LISP records.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix)
  (require :sb-md5))

(defpackage #:eikonal.harness.spill.spill-local
  (:use #:cl)
  (:import-from #:eikonal.harness.spill.spill
                #:spill-store
                #:spill-locator
                #:save-text
                #:save-text-spill-owner
                #:save-text-spill-suggested-name
                #:save-text-spill-content
                #:spill-owner-session-id)
  (:export
   ;; the backend
   #:local-spill-store
   #:local-spill-store-root
   #:local-spill-store-cleanup-period-days
   #:local-spill-store-gather-roots
   #:local-spill-store-default-roots-base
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
