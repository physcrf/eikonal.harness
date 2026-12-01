;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the credentials seam supplies the vocabulary and the
;;;; service key the caller resolves, and the native package supplies the
;;;; provider.  The seam's `credentials' symbol is the same one the adapter's
;;;; `:provide' mapping installs, so a test's HOST-SERVICE call and a consumer's
;;;; import name one symbol.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.credentials-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.credentials.credentials
        #:eikonal.harness.native.credentials-local)
  (:import-from #:eikonal.harness.util.launch-environment
                #:create-launch-environment-snapshot)
  (:import-from #:eikonal.harness.native.service
                #:service-activation-failed
                #:service-activation-failed-cause)
  (:export #:run-tests))
