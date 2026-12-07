;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.tool-todo/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.config
        #:eikonal.harness.native.tool-todo)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
