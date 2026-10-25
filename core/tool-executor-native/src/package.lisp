;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.core.tool-executor-native
  (:use #:cl)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:make-native-tool-executor
                #:tool-runtime-set-executor)
  (:export #:native-tool-executor))
