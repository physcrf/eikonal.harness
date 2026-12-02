;;;; package.lisp --- test package

(defpackage #:eikonal.harness.boot.app-boot/tests
  ;; The system under test is used rather than prefixed, because the tests read the
  ;; conditions, the diagnostics, and the layers the boot glue defines.
  (:use #:cl #:fiveam #:eikonal.harness.boot.app-boot)
  (:import-from #:eikonal.harness.native.config
    #:schema-array
    #:schema-const
    #:schema-default
    #:schema-description
    #:schema-function
    #:schema-lazy
    #:schema-max
    #:schema-min
    #:schema-natural
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-string
    #:schema-transform)
  (:export #:run-tests #:app-boot-suite))
