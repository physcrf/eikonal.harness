;;;; index.lisp --- the storage hub as a native service
;;;;
;;;; Ported from EIKONAL.HARNESS.STORAGE.STORAGE's hub.  The hub performs no IO:
;;;; it owns a named-backend registry and the mounted data forms, and its methods
;;;; are specialized on this class, so a consumer holding the object reads it
;;;; through the same generic functions.  The class is deliberately NOT a subclass
;;;; of the ported `storage' class: that class is a framework service, and
;;;; providing a framework service through the adapter re-enters the framework's
;;;; own service machinery.

(in-package #:eikonal.harness.native.storage)

(define-service storage-hub
    (:documentation
     "The storage hub: a named-backend registry and the mounted data forms.

Registered by the composition under the consumer-visible `storage' symbol through
the adapter's provide mapping.")
  ((backend :initform (make-backend-registry) :reader storage-hub-backend)
   (forms :initform (make-hash-table :test #'eq) :accessor storage-hub-forms)))

(defmethod storage-backend-registry ((hub storage-hub))
  "The named-backend registry HUB owns."
  (storage-hub-backend hub))

(defmethod storage-mount-form ((hub storage-hub) form facility)
  "Mount FACILITY as FORM on HUB, answering the disposer that unmounts it.

A taken form key signals DUPLICATE-MOUNT-ERROR; the disposer removes only its own
mounting, so one that fires after a re-mount leaves the successor in place."
  (let ((forms (storage-hub-forms hub)))
    (when (nth-value 1 (gethash form forms))
      (error 'duplicate-mount-error :name form))
    (setf (gethash form forms) facility)
    (lambda ()
      (when (eq (gethash form forms) facility)
        (remhash form forms)))))

(defmethod storage-form ((hub storage-hub) form)
  "The facility mounted as FORM, or FORM-NOT-MOUNTED-ERROR."
  (multiple-value-bind (facility present) (gethash form (storage-hub-forms hub))
    (unless present
      (error 'form-not-mounted-error :name form))
    facility))

(defmethod storage-domain ((hub storage-hub))
  "The domain data form mounted on HUB."
  (storage-form hub :domain))
