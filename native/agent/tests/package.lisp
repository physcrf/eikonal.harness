;;;; package.lisp --- test package

(defpackage #:eikonal.harness.native.agent/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.agent)
  (:import-from #:eikonal.harness.native.host
                #:make-context
                #:context-get
                #:dispose-context
                #:fiber-ctx
                #:fiber-dispose
                #:fiber-state
                #:service-ctx)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:event-data
                #:event-seq
                #:event-type
                #:session-append
                #:session-create
                #:session-events)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:encode-message)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
