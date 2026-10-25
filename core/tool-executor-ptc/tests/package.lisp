;;;; package.lisp --- test package

(defpackage #:eikonal.harness.core.tool-executor-ptc/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.core.tool-executor-ptc)
  (:import-from #:eikonal.harness.core.tools
                #:+run-code-name+
                #:+tool-runtime-service-name+
                #:tool-executor-conflict-error
                #:tool-executor-describe
                #:tool-executor-mode
                #:tool-runtime-executor
                #:tool-runtime-get
                #:tool-runtime-set-executor)
  (:export #:run-tests))
