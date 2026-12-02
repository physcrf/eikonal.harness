;;;; package.lisp --- test package

(defpackage #:eikonal.harness.native.tool-executor-ptc/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.tool-executor-ptc)
  (:import-from #:eikonal.harness.native.ptc-runtime
                #:ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-isolation)
  (:import-from #:eikonal.harness.native.tools
                #:+run-code-name+
                #:+tool-runtime-service-name+
                #:tool-executor-conflict-error
                #:tool-executor-describe
                #:tool-executor-mode
                #:tool-runtime-executor
                #:tool-runtime-get
                #:tool-runtime-max-parallel-sub-calls
                #:tool-runtime-set-executor)
  (:export #:run-tests))
