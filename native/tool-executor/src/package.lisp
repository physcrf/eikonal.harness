;;;; package.lisp --- native execution selection as a native service

(defpackage #:eikonal.harness.native.tool-executor
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:make-native-tool-executor
                #:tool-runtime-set-executor)
  (:export
   #:native-executor #:make-native-executor
   #:native-executor-registry #:native-executor-disposer))
