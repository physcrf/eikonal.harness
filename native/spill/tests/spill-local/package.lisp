;;;; package.lisp --- test package
;;;;
;;;; EIKONAL.HARNESS.FS.FS-LOCAL is imported rather than used: the scratch cleanup needs one
;;;; function from it, `directory-entry-names', which is the real `readdir' the
;;;; removal below has to enumerate with.
;;;;
;;;; CORDIS is not USEd: the fixtures mount the native service through the compat
;;;; bridge and name the framework's functions and states by package prefix, so
;;;; the suite keeps the native service names unshadowed.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix)
  (require :sb-md5))

(defpackage #:eikonal.harness.native.spill-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.spill-local
        #:eikonal.harness.native.spill)
  (:import-from #:eikonal.harness.native.fs-local
                #:directory-entry-names)
  (:export #:run-tests))
