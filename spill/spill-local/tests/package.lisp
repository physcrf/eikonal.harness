;;;; package.lisp --- test package
;;;;
;;;; DSH.FS.FS-LOCAL is imported rather than used: the scratch cleanup needs one
;;;; function from it, `directory-entry-names', which is the real `readdir' the
;;;; removal below has to enumerate with.

(defpackage #:dsh.spill.spill-local/tests
  (:use #:cl #:fiveam #:dsh.spill.spill-local #:dsh.spill.spill)
  (:import-from #:dsh.fs.fs-local
                #:directory-entry-names)
  (:export #:run-tests))
