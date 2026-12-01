;;;; package.lisp --- the probe suite's package

(defpackage #:eikonal.harness.experimental.native-probe/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.native-probe)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests))
