;;;; index.lisp --- the storage hub service
;;;;
;;;; Port of packages/storage/storage/src/index.ts.
;;;;
;;;; The hub: a named-backend registry plus mounted data-form facilities.  It
;;;; performs no IO — backends own media, data forms own semantics — and the
;;;; domain form is the first form this port mounts.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A form key is a keyword
;;;;     `keyof StorageForms' is the string literal `'domain''.  A key of a
;;;;     closed vocabulary is a keyword here, so `:domain' is the one form key.
;;;;     The declaration merging that lets a form owner extend `StorageForms' has
;;;;     no counterpart: a form owner mounts a facility, and the accessor a
;;;;     consumer calls is the owner's own.
;;;;   `mount' answers a closure rather than registering an effect
;;;;     The original's `mount' returns a plain function, and so does this one.
;;;;     The hub's table is not the context's effect machinery, so nothing here
;;;;     unwinds on disposal; a caller that wants that wraps the closure.
;;;;   `storageBackendServiceKey' answers a string
;;;;     The key names a backend the deployment chose, so it cannot be a keyword
;;;;     of this package.  The original builds a string and so does the port,
;;;;     which is what a loader row injects.

(in-package #:eikonal.harness.storage.storage)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defconstant +storage-service-name+ 'storage
  "The name the storage hub registers under, as a context key.

The original names it with the string \"storage\", which is the property a
consumer reaches.  A symbol is what this port's service names are, and a consumer
imports this constant rather than writing the spelling a second time.")

(cordis:defservice storage (cordis:service)
    ((backend :initform (make-backend-registry) :reader storage-backend-registry)
     (forms :initform (make-hash-table :test #'eq) :reader %forms))
  :provide +storage-service-name+
  :documentation
  "The storage hub, registered as the `storage` service.

Backends register under a name the deployment chooses and stay mounted beside
their siblings; data forms mount under a key of the hub's own vocabulary and are
reached with STORAGE-FORM.  The hub itself performs no IO.

Semantics every consumer relies on:

  - A consumer resolves a backend by name through the hub's registry, and a name
    that is absent fails with BACKEND-NOT-FOUND-ERROR rather than answering NIL.
  - Registering a taken name fails with DUPLICATE-BACKEND-ERROR, and the disposer
    a registration answers removes only its own contribution, so a disposer that
    fires after a re-registration leaves the successor in place.  Mounting a
    taken form key follows the same two rules.
  - A registration and a mounting are effects the caller owns: a disposer does
    not close what it removes.  A backend's plugin unregisters it and closes it
    after, in that order.")

;;; ---------------------------------------------------------------------------
;;; Reaching a backend
;;; ---------------------------------------------------------------------------

(defun storage-backend-service-key (name)
  "The lifecycle-only service key one named backend provides.

A backend plugin provides this key so that a data form injecting it cannot
activate before that backend registers, even though callers keep resolving
backends through the hub's registry.  NAME is the registry name, and the key is a
string built from it because the name is open rather than a keyword."
  (format nil "storage.backend.~a" name))

;;; ---------------------------------------------------------------------------
;;; Mounting a data form
;;; ---------------------------------------------------------------------------

(defgeneric storage-mount-form (storage form facility)
  (:documentation
   "Mount FACILITY as FORM on STORAGE, and answer the disposer that unmounts it.

FORM is a key of the hub's vocabulary — `:domain' — and a key that is already
mounted signals DUPLICATE-MOUNT-ERROR rather than replacing the facility there.
The disposer removes only its own mounting, so one that fires after a re-mount
leaves the successor mounted."))

(defmethod storage-mount-form ((storage storage) form facility)
  (let ((forms (%forms storage)))
    (when (nth-value 1 (gethash form forms))
      (error 'duplicate-mount-error :name form))
    (setf (gethash form forms) facility)
    (lambda ()
      (when (eq (gethash form forms) facility)
        (remhash form forms)))))

(defgeneric storage-form (storage form)
  (:documentation
   "The facility mounted on STORAGE as FORM.

Signals FORM-NOT-MOUNTED-ERROR when nothing is mounted under FORM.  A consumer
reading a form its deployment did not mount is a misconfiguration, which is what
the original's `form()' throws for, so this does not answer NIL."))

(defmethod storage-form ((storage storage) form)
  (multiple-value-bind (facility present) (gethash form (%forms storage))
    (unless present
      (error 'form-not-mounted-error :name form))
    facility))

(defgeneric storage-domain (storage)
  (:documentation
   "The domain data form mounted on STORAGE.

The first form this port has a consumer for, and the only key the hub names.
Its own reader lives in the domain layer; this accessor is what the original's
`storage.domain' getter is."))

(defmethod storage-domain ((storage storage))
  (storage-form storage :domain))
