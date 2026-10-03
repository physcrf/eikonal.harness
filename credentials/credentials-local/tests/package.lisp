;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the credentials seam supplies the vocabulary and the
;;;; service name the caller resolves, and this package supplies the provider.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:dsh.credentials.credentials-local/tests
  (:use #:cl #:fiveam
        #:dsh.credentials.credentials
        #:dsh.credentials.credentials-local)
  (:import-from #:dsh.util.launch-environment
                #:create-launch-environment-snapshot
                #:+dsh-launch-environment-key+)
  (:export #:run-tests))
