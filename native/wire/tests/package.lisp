;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.wire/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.wire)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-stringify
                #:json-object-field)
  (:export #:run-tests))
