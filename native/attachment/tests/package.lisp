;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The native seam package is USEd, because the suite instantiates the
;;;; abstract ATTACHMENT-STORE and calls every protocol, vocabulary, and failure
;;;; name through the same spelling a consumer imports.  The abort-signal
;;;; constructors are imported from the timeout system, which is where the
;;;; source's `AbortController' lives.

(defpackage #:eikonal.harness.native.attachment/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.attachment)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
