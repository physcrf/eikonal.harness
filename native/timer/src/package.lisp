;;;; package.lisp --- package definition
;;;;
;;;; The source package is CORDIS-TIMER.  This is the native re-home of it:
;;;; the six helpers are ordinary functions over the native service instead of
;;;; context members mixed onto the root context, and the timer lifetime is the
;;;; service's own abort signal instead of a Cordis fiber effect.
;;;;
;;;; The helpers keep the source's two overloads and their names, so a caller
;;;; reads `(timer-timeout service callback delay)' where the source read
;;;; `(timer-timeout ctx callback delay)'.  The reading context is no longer a
;;;; separate argument because the service owns everything the context used to
;;;; own: the registrations, their disposers, and the cancel lifetime.
;;;;
;;;; The native service protocol is USEd because TIMER-SERVICE is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT supplies the abort signal that stands in for
;;;; the disposed fiber; nothing else is imported.

(defpackage #:eikonal.harness.native.timer
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:make-abort-signal)
  (:export
   ;; the key a consumer resolves the service by, and the service itself
   #:+timer-service-name+
   #:timer-service #:make-timer-service #:timer-service-p
   #:timer-service-context #:timer-service-lifetime
   #:timer-service-disposers #:timer-service-stopped-p
   #:timer-p

   ;; the helpers, each taking the service first
   #:timer-timeout #:timer-interval #:timer-throttle #:timer-debounce
   #:timer-set-timeout #:timer-set-interval
   ;; the two forms that block instead of awaiting
   #:timer-wait #:timer-ticks
   #:ticker #:ticker-p #:ticker-next #:ticker-stop

   ;; what a throttled or debounced helper returns
   #:scheduled #:scheduled-p #:make-scheduled
   #:scheduled-call #:scheduled-dispose

   ;; refusals this module authors itself
   #:timer-error #:timer-error-code
   #:context-disposed-error))
