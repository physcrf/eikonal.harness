;;;; package.lisp --- test package
;;;;
;;;; EIKONAL.HARNESS.FS.FS-LOCAL is imported rather than used: the scratch cleanup needs one
;;;; function from it, `directory-entry-names', which is the real `readdir' the
;;;; removal below has to enumerate with.

(defpackage #:eikonal.harness.spill.spill-local/tests
  (:use #:cl #:fiveam #:eikonal.harness.spill.spill-local #:eikonal.harness.spill.spill)
  (:import-from #:eikonal.harness.fs.fs-local
                #:directory-entry-names)
  (:export #:run-tests))
