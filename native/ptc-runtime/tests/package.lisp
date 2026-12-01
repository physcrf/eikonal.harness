;;;; package.lisp --- test package
;;;;
;;;; The native package is used, not imported from: the service, its exclusion
;;;; tables, and its protocol generics are resolved by the names a consumer would
;;;; read, and the service key is the one re-exported legacy symbol so the
;;;; fixture's `:provide' mapping and the tests' reads meet the same key
;;;; production consumers do.
;;;;
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT is imported from rather than used, because only
;;;; its abort signal is needed — the one piece of the original's platform this
;;;; seam names.

(defpackage #:eikonal.harness.native.ptc-runtime/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.ptc-runtime)
  (:import-from #:eikonal.harness.native.service
                #:activate
                #:deactivate)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export #:run-tests))
