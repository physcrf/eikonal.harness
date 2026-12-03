;;;; package.lisp --- package definition
;;;;
;;;; The original is a zero-dependency module, and this port keeps that.  It
;;;; needs nothing from a framework, and its only outside help is SBCL's POSIX layer,
;;;; which is loaded here rather than assumed: the standard cannot create a file
;;;; exclusively and state its permission bits in the same call, and a CHMOD
;;;; afterwards is the race the original exists to avoid.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.util.atomic-write
  (:use #:cl)
  (:export
   ;; replacement
   #:write-file-atomic
   ;; directory creation at a stated mode, for a caller that must lock first
   #:ensure-directories
   #:ensure-directory-tree
   ;; cross-process writer lock
   #:with-file-lock
   ;; failure
   #:atomic-write-error #:atomic-write-error-code
   #:temp-file-exists-error #:temp-file-exists-error-path
   #:file-lock-timeout
   #:file-lock-timeout-path))
