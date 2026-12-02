;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.native.tool-executor-ptc
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:+run-code-name+
                #:execute-tool-batch
                #:tool-executor
                #:tool-executor-describe
                #:tool-executor-execute
                #:tool-executor-mode
                #:tool-runtime-set-executor
                #:tool-runtime-set-max-parallel-sub-calls
                #:tool-runtime-transport-schema)
  (:export
   ;; the executor
   #:ptc-executor #:make-ptc-executor
   ;; the service
   #:ptc-tool-executor-service #:make-ptc-tool-executor-service
   #:ptc-tool-executor-service-registry
   #:ptc-tool-executor-service-max-parallel-sub-calls
   #:ptc-tool-executor-service-disposer))
