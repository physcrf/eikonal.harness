;;;; package.lisp --- test package
;;;;
;;;; Both source packages are `:use'd.  The backend's own names are what a case
;;;; reads, and the seam's vocabulary -- spawn specs, the handle readers, the
;;;; service name, the collect-mode predicates -- is what it builds those cases
;;;; with, so importing one without the other would mean writing the same name
;;;; twice in every test.
;;;;
;;;; DSH.UTIL.TIMEOUT is imported rather than `:use'd, because only its abort
;;;; signal is reached from here; SBCL's POSIX layer is not `:use'd at all, so
;;;; the descriptor-level calls the scratch fixtures make stay visible where they
;;;; are used.

(defpackage #:dsh.subprocess.subprocess-local/tests
  (:use #:cl #:fiveam
        #:dsh.subprocess.subprocess
        #:dsh.subprocess.subprocess-local)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export #:run-tests))
