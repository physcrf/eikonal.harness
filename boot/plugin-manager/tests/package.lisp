;;;; package.lisp --- test package definition

;; The patch-layer tests read back the permission bits the layer was written
;; with, which is a POSIX call rather than a Common Lisp one.
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.boot.plugin-manager/tests
  ;; The boot glue is used alongside the system under test because the patch
  ;; layer tests read the file back with the same reader a boot would.
  (:use #:cl #:fiveam #:eikonal.harness.boot.plugin-manager #:eikonal.harness.boot.app-boot)
  (:export #:run-tests))
