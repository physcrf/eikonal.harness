;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the name a consumer would read, so the test has to reach that same name.
;;;;
;;;; DSH.UTIL.TIMEOUT is imported from rather than used, because only its abort
;;;; signal is needed — the one piece of the original's platform this seam names.

(defpackage #:dsh.ptc-runtime.ptc-runtime/tests
  (:use #:cl #:fiveam #:dsh.ptc-runtime.ptc-runtime)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export #:run-tests))
