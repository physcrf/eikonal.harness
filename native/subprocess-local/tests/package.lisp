;;;; package.lisp --- test package
;;;;
;;;; Both the native backend and the legacy seam are `:use'd.  The backend's own
;;;; names are what a case reads, and the seam's vocabulary -- spawn specs, the
;;;; handle readers, the service name, the collect-mode predicates -- is what it
;;;; builds those cases with, so importing one without the other would mean
;;;; writing the same name twice in every test.
;;;;
;;;; The backend is a native service, so a fixture mounts it through the compat
;;;; adapter and reads it back with NATIVE.COMPAT:HOST-SERVICE, the route a
;;;; production consumer takes.  The seam's abstract SUBPROCESS-RUNTIME class is
;;;; still USEd in from EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS: its protocol
;;;; generics are what the backend implements.
;;;;
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT is imported rather than `:use'd, because only its abort
;;;; signal is reached from here; SBCL's POSIX layer is not `:use'd at all, so
;;;; the descriptor-level calls the scratch fixtures make stay visible where they
;;;; are used.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.subprocess-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.subprocess.subprocess
        #:eikonal.harness.native.subprocess-local)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export #:run-tests))
