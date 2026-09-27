;;;; package.lisp --- package definition
;;;;
;;;; The original's helper names are JavaScript methods mixed onto `ctx`, so a
;;;; caller writes `ctx.timeout(cb, ms)`.  Here the members live on the service
;;;; as slots holding closures, CONTEXT-MIXIN exposes them under the original's
;;;; names, and the functions below are what those closures call.

(defpackage #:cordis-timer
  (:use #:cl)
  (:export
   ;; the service
   #:timer #:timer-p #:make-timer
   ;; helpers, each taking the reading context first
   #:timer-timeout #:timer-interval #:timer-throttle #:timer-debounce
   #:timer-set-timeout #:timer-set-interval
   ;; the two forms that block instead of awaiting
   #:timer-wait #:timer-ticks
   #:ticker #:ticker-p #:ticker-next #:ticker-stop
   ;; the names the helpers are mixed onto the context under, which a caller needs
   ;; in order to read them back
   #:timeout #:interval #:throttle #:debounce #:set-timeout #:set-interval
   ;; what a throttled or debounced helper returns
   #:scheduled #:scheduled-p #:make-scheduled
   #:scheduled-call #:scheduled-dispose
   ;; refusals this module authors itself
   #:timer-error #:timer-error-code
   #:context-disposed-error))
