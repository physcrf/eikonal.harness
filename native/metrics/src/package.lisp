;;;; package.lisp --- the derived session metrics package

(defpackage #:eikonal.harness.native.metrics
  (:use #:cl)
  (:import-from #:eikonal.harness.native.host
                #:context-on)
  (:import-from #:eikonal.harness.native.session
                #:event-data
                #:event-message
                #:event-time
                #:event-type
                #:handle-event
                #:session-id
                #:tool-call-event-call-id
                #:tool-call-event-name
                #:tool-call-event-step
                #:tool-call-event-turn)
  (:import-from #:eikonal.harness.native.llm
                #:message-is-error
                #:message-source
                #:message-source-call-id
                #:message-source-model
                #:message-source-provider)
  (:export
   ;; the collector
   #:session-metrics
   #:session-metrics-p
   #:make-session-metrics
   #:session-metrics-sink
   #:session-metrics-observe
   #:attach-session-metrics))
