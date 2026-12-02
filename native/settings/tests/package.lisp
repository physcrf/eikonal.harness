;;;; package.lisp --- test package
;;;;
;;;; The native package is used, not imported from: the seam is resolved by the
;;;; caller's own symbol, and the native package authors the `settings' key, so the
;;;; test reaches the same key a consumer would.  The provider fixture lives in the
;;;; shared settings testkit, which mounts the native service through the adapter
;;;; and provides it under that key.

(defpackage #:eikonal.harness.native.settings/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.settings)
  (:import-from #:eikonal.harness.native.config
    #:schema-array
    #:schema-const
    #:schema-copy
    #:schema-default
    #:schema-dict
    #:schema-dict-entries
    #:schema-meta
    #:schema-number
    #:schema-object
    #:schema-role
    #:schema-string
    #:schema-union
    #:schema-validate)
  (:export #:run-tests))
