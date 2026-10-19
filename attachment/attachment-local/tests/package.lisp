;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the attachment seam supplies the vocabulary and the
;;;; shapes a consumer holds, and this package supplies the provider.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.attachment.attachment-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.attachment.attachment
        #:eikonal.harness.attachment.attachment-local)
  (:export #:run-tests))
