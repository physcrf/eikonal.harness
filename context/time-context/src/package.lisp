;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.context.time-context
  (:use #:cl)
  (:export
   #:parse-zone
   #:zone-label
   #:zone-offset-seconds
   #:format-timestamp
   #:format-duration
   #:render-time-text
   #:+default-refresh-interval-ms+
   #:validate-refresh-interval
   #:time-context-state
   #:make-time-context-state
   #:time-context-state-last-message-time
   #:time-context-state-last-injection-time
   #:time-context-state-last-turn-injection-time
   #:apply-time-context
   #:should-inject-p
   #:previous-for-step
   #:append-injection
   #:state->json #:json->state
   #:time-context-projection-definition
   #:install-time-context
   #:time-context-now-ms
   #:make-time-context-state))
