;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the seam is resolved by the
;;;; name a consumer would read, so the test has to reach that same name.
;;;;
;;;; SB-POSIX is not `:use'd.  The control-channel case works on real
;;;; descriptors and names the few calls it makes with their package prefix, so
;;;; the set it may reach is visible where it is used rather than everywhere.

(defpackage #:eikonal.harness.subprocess.subprocess/tests
  (:use #:cl #:fiveam #:eikonal.harness.subprocess.subprocess)
  (:export #:run-tests))
