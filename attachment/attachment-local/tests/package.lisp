;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the attachment seam supplies the vocabulary and the
;;;; shapes a consumer holds, and this package supplies the provider.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:dsh.attachment.attachment-local/tests
  (:use #:cl #:fiveam
        #:dsh.attachment.attachment
        #:dsh.attachment.attachment-local)
  (:import-from #:dsh.util.home-paths
                #:resolve-dsh-home)
  (:export #:run-tests))
