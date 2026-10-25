;;;; package.lisp --- test package

(defpackage #:eikonal.harness.core.tool-executor-native/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.core.tool-executor-native)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-executor-conflict-error
                #:tool-runtime-executor
                #:tool-runtime-set-executor)
  (:export #:run-tests))
