;;;; package.lisp --- test package
;;;;
;;;; Both packages are used: the attachment seam supplies the vocabulary and the
;;;; shapes a consumer holds, and this package supplies the provider.
;;;;
;;;; The fixture mounts the native provider through the compat bridge, so the
;;;; bridge's plugin class is named in full at the mount; the provider takes no
;;;; host service, so no other instance is resolved, and the only lifecycle name
;;;; the cases call directly is ACTIVATE.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.attachment-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.attachment.attachment
        #:eikonal.harness.native.attachment-local)
  (:import-from #:eikonal.harness.native.service
                #:activate)
  (:export #:run-tests))
