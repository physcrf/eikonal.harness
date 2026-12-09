;;;; package.lisp --- the cooperative tool-call timeout enforcer as a native service

(defpackage #:eikonal.harness.native.timeout-policy
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-name
                #:execution-signal
                #:tool-runtime-get)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:+default-tool-timeout-ms+
                #:deadline-dispose
                #:deadline-signal
                #:make-deadline
                #:timeout-of)
  (:export
   #:timeout-policy #:make-timeout-policy
   #:timeout-policy-registry #:timeout-policy-on
   #:timeout-policy-default-timeout-ms
   #:+tool-timeout+ #:+default-dispatch-timeout-ms+))
