;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The native seam package is USEd, because the suite constructs the abstract
;;;; service and calls every grammar, record, and failure name through the same
;;;; spelling a consumer imports.  HOST-SERVICE is imported because the fixture
;;;; mounts the memory provider through the compat adapter and resolves it the
;;;; way a consumer does, under the seam's own key.

(defpackage #:eikonal.harness.native.credentials/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.credentials)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:export #:run-tests))
