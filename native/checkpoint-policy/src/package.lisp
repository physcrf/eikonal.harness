;;;; package.lisp --- semantic durability checkpoints as a native service

(defpackage #:eikonal.harness.native.checkpoint-policy
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-parent
                #:execution-signal
                #:tool-aborted-before-dispatch-result)
  (:import-from #:eikonal.harness.native.session
                #:session-store-flush
                #:session-store-get
                #:+sessions-service-name+)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:export
   #:checkpoint-policy #:make-checkpoint-policy
   #:checkpoint-policy-store #:checkpoint-policy-on
   #:checkpoint-failed #:checkpoint-failed-cause
   #:retry-checkpoint #:skip-checkpoint
   ))
