;;;; registry.lisp --- the hub's named-backend table
;;;;
;;;; Port of packages/storage/storage/src/registry.ts.
;;;;
;;;; Multiple backends stay mounted side by side.  Which backend serves which
;;;; consumer is the consumer's configuration — the domain layer's route table —
;;;; and never a hub-global choice, so this table only maps a name to a backend.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A name is a string, and the table compares with EQUAL
;;;;     A backend name belongs to the deployment — `\"json\"', `\"tenant-a\"' —
;;;;     so it is not a keyword of this package and the table cannot compare with
;;;;     EQL, which is what a symbol-keyed table here would use.
;;;;   The name list is a fresh list
;;;;     `names()' builds an array per call so a caller cannot reach the table
;;;;     through what it answers.  A freshly consed list is the same guarantee.

(in-package #:eikonal.harness.native.storage-protocol)

(defclass backend-registry (eikonal.harness.storage.storage:backend-registry)
  ((backends :initform (make-hash-table :test #'equal)
             :reader %backends))
  (:documentation
   "The hub's mutable name-to-backend table.

The source class is a superclass on purpose: the source registry operations are
plain functions rather than generics, so a registry this package makes must be a
source registry for them to read its table.  The `backends' slot here shadows the
source slot, and both readers see this one effective slot.

Registration is an effect: BACKEND-REGISTRY-REGISTER answers the disposer that
removes the name again, and disposal does not close the backend.  The plugin that
owns a backend unregisters first and closes after."))

(defun make-backend-registry ()
  "A fresh, empty registry."
  (make-instance 'backend-registry))

(defun backend-registry-register (registry name backend)
  "Register BACKEND under NAME in REGISTRY, and answer the disposer that removes it.

Signals DUPLICATE-BACKEND-ERROR when NAME is taken, rather than replacing the
registration already there.  The disposer removes only this registration's
contribution: after a dispose and a re-registration under the same name, a stale
disposer firing a second time leaves the successor in place."
  (let ((backends (%backends registry)))
    (when (nth-value 1 (gethash name backends))
      (error 'duplicate-backend-error :name name))
    (setf (gethash name backends) backend)
    (lambda ()
      (when (eq (gethash name backends) backend)
        (remhash name backends)))))

(defun backend-registry-get (registry name)
  "The backend REGISTRY holds under NAME.

Signals BACKEND-NOT-FOUND-ERROR when no backend is registered under it; the
condition carries the names that are, so the diagnostic says what the deployment
configured instead of only what was asked for."
  (multiple-value-bind (backend present) (gethash name (%backends registry))
    (unless present
      (error 'backend-not-found-error
             :name name
             :registered (backend-registry-names registry)))
    backend))

(defun backend-registry-names (registry)
  "The names REGISTRY holds, as a fresh list, in no promised order."
  (let ((names '()))
    (maphash (lambda (name backend)
               (declare (ignore backend))
               (push name names))
             (%backends registry))
    names))
