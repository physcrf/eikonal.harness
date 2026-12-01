;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.storage/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.storage)
  (:import-from #:eikonal.harness.native.storage-protocol
                #:storage-error
                #:storage-error-code
                #:storage-mount-form
                #:storage-form
                #:storage-domain
                #:storage-backend-registry
                #:make-backend-registry
                #:backend-registry)
  (:export #:run-tests))
