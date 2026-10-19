;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the credentials seam supplies the vocabulary and the
;;;; service name the caller resolves, and this package supplies the provider.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.credentials.credentials-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.credentials.credentials
        #:eikonal.harness.credentials.credentials-local)
  (:import-from #:eikonal.harness.util.launch-environment
                #:create-launch-environment-snapshot
                #:+dsh-launch-environment-key+)
  (:export #:run-tests))
