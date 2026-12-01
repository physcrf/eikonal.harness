;;;; package.lisp --- mount helper for the native local subprocess backend

(defpackage #:eikonal.harness.test-support.subprocess-testkit
  (:use #:cl)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+)
  (:export #:mount-native-subprocess
           #:make-native-subprocess))
