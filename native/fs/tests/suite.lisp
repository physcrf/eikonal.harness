;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.fs/tests)

(def-suite fs-suite
  :description "The filesystem seam: registration, disposal, and the provider contract.")

(in-suite fs-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------
;;; The source mounted the fake backend as a Cordis plugin, which registered it
;;; under the base class's pinned "fs" name.  The native fake is a native service,
;;; so the shared testkit mounts it through the compat adapter and maps its own
;;; service name onto +FS-SERVICE-NAME+ — the key a consumer reads.  The rest of
;;; the suite therefore reads the same `fs` key the source did.

(defun mount-fake ()
  "Mount a fresh fake backend and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context))
        (filesystem (make-instance 'fake-file-system :name :fake-file-system)))
    (multiple-value-bind (service fiber)
        (eikonal.harness.test-support.fs-testkit:mount-native-fs ctx filesystem)
      (declare (ignore service))
      (values ctx fiber))))

(defun fake-of (ctx)
  "The `fs` service CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +fs-service-name+))

(defun octets (string)
  "STRING as the octet vector a raw read answers with."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun joined-text (chunks)
  "The text CHUNKS carry, which is what a consumer of a chunk stream reads."
  (apply #'concatenate 'string (coerce chunks 'list)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests fs-suite "Native filesystem seam")
