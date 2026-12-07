;;;; package.lisp --- the storage hub as a native service

(defpackage #:eikonal.harness.native.storage
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.storage-protocol
                #:+storage-service-name+
                #:make-backend-registry
                #:backend-registry
                #:backend-registry-register
                #:storage-backend-registry
                #:storage-mount-form
                #:storage-form
                #:storage-domain
                #:duplicate-mount-error
                #:form-not-mounted-error)
  (:export
   #:storage-hub #:make-storage-hub
   #:storage-hub-backend #:storage-hub-forms
   #:+storage-service-name+))
