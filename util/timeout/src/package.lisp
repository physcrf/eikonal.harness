;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.timeout
  (:use #:cl)
  (:export
   ;; the abort signal, which the original takes from the platform
   #:abort-signal #:abort-signal-p #:make-abort-signal
   #:abort-signal-aborted-p #:abort-signal-reason
   #:abort-signal-abort #:abort-signal-listen
   #:fuse-abort-signals
   ;; classifying an abort
   #:timeout-reason #:timeout-reason-code #:timeout-reason-seconds
   #:timeout-of
   #:clamp-timeout
   ;; the one tool-dispatch budget shared by tools and timeout-policy
   #:+default-tool-timeout-ms+
   #:+dispatch-timeout-margin-ms+
   ;; failure
   #:timeout-error #:timeout-error-code
   #:invalid-timeout-error #:invalid-timeout-error-name
   #:idle-watchdog-disposed-error #:idle-watchdog-busy-error
   ;; one unit of work under a deadline
   #:deadline #:deadline-p #:make-deadline
   #:deadline-signal #:deadline-dispose
   ;; a rearmable idle watchdog around one outstanding read
   #:idle-watchdog #:idle-watchdog-p #:make-idle-watchdog
   #:idle-watchdog-signal #:idle-watchdog-next
   #:idle-watchdog-pulse #:idle-watchdog-dispose))
