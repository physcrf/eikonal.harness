;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the settings seam supplies the vocabulary and the
;;;; service name the caller resolves, and this package supplies the provider.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:dsh.settings.settings-file/tests
  (:use #:cl #:fiveam #:dsh.settings.settings #:dsh.settings.settings-file)
  (:export #:run-tests))
