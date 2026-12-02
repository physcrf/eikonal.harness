;;;; package.lisp --- mount helper for the native tool registry

(defpackage #:eikonal.harness.test-support.tools-testkit
  (:use #:cl)
  (:import-from #:eikonal.harness.native.tools
                #:make-tool-runtime-service
                #:+tool-runtime-service-name+)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:export #:mount-native-tool-runtime))
