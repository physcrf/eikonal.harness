;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.core.tool-executor-ptc
  (:use #:cl)
  (:import-from #:eikonal.harness.core.tools
                #:+run-code-name+
                #:+tool-runtime-service-name+
                #:execute-tool-batch
                #:tool-executor
                #:tool-executor-describe
                #:tool-executor-execute
                #:tool-executor-mode
                #:tool-runtime-set-executor
                #:tool-runtime-transport-schema)
  (:export #:ptc-executor
           #:make-ptc-executor
           #:ptc-tool-executor))
