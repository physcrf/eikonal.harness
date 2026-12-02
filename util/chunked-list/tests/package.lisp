;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.chunked-list/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.chunked-list)
  (:import-from #:eikonal.harness.native.config
                #:schema-number
                #:schema-resolve
                #:schema-to-string
                #:validation-error))
