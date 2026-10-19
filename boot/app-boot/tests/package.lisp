;;;; package.lisp --- test package

(defpackage #:eikonal.harness.boot.app-boot/tests
  ;; The system under test is used rather than prefixed, because the tests read the
  ;; conditions, the diagnostics, and the layers the boot glue defines.
  (:use #:cl #:fiveam #:eikonal.harness.boot.app-boot)
  (:export #:run-tests #:app-boot-suite))
