;;;; package.lisp --- test package definition
;;;;
;;;; The native package is used, because the service class, the vocabulary, and
;;;; the SAVE-TEXT generic are resolved by the names a consumer would read.
;;;; CORDIS is not USEd: the fixtures mount the native service through the compat
;;;; bridge and name the framework's functions and states by package prefix.

(defpackage #:eikonal.harness.native.spill/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.spill)
  (:export #:run-tests))
