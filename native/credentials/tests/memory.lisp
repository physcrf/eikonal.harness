;;;; memory.lisp --- the in-memory provider fixture
;;;;
;;;; Port of `tests/memory.ts`: the smallest real subclass of the service
;;;; definition, used by the seam's own suite in place of a file- or
;;;; network-backed provider.  It lives in tests/ because production providers
;;;; live in their own packages.
;;;;
;;;; Two differences from the original, both recorded in the migration
;;;; playbook's P3 recipe:
;;;;
;;;;   The seed map is a constructor argument
;;;;     The original's seed is the plugin configuration, because a Common Lisp
;;;;     service was constructed by the framework from the config its fiber
;;;;     resolved.  A native service is constructed by its composition root, so
;;;;     the seed arrives as MAKE-MEMORY-CREDENTIALS' `:seed' argument — the
;;;;     constructor-injection rule the native architecture states.
;;;;   The provider subclasses the native abstract class
;;;;     It still inherits the one thing it needs from the seam — the
;;;;     registration-context slot and CORDIS:SERVICE-CTX, which the committed
;;;;     change fan-out reads.

(in-package #:eikonal.harness.native.credentials/tests)

(defclass memory-credentials (credentials)
  ((store :initform (make-hash-table :test #'equal)
          :accessor memory-credentials-store)
   (records :initform (make-hash-table :test #'equal)
            :accessor memory-credentials-records))
  (:documentation
   "In-memory credentials provider: one always-writable `memory` source.

The store is seeded from a plist keyed by reference.  Records are kept in a second
table, so the two key spaces stay as separate here as they are in the seam."))

(defun make-memory-credentials (&key seed context (name :memory-credentials))
  "A provider seeded from SEED, with CONTEXT as the notification bus and NAME.

SEED is a plist keyed by reference, standing in for the original's plugin
configuration.  CONTEXT is the surrounding tree's context, which the seam's
committed-change fan-out dispatches through."
  (let ((provider (make-instance 'memory-credentials :context context :name name)))
    (loop for (ref value) on seed by #'cddr
          do (setf (gethash ref (memory-credentials-store provider)) value))
    provider))

(defmethod credential-resolve ((provider memory-credentials) ref)
  "An empty stored value is absent, exactly as the seam requires."
  (let ((value (gethash ref (memory-credentials-store provider))))
    (when (and value (plusp (length value)))
      (list :value value :source "memory"))))

(defmethod credential-describe ((provider memory-credentials) ref)
  "Configured state and source, with no member a value could ride in."
  (let ((value (gethash ref (memory-credentials-store provider))))
    (if (and value (plusp (length value)))
        (list :configured t :source "memory" :writable t)
        (list :configured nil :writable t))))

(defmethod credential-set ((provider memory-credentials) ref value)
  (when (zerop (length value))
    (error "memory credentials: an empty value cannot be stored; use unset"))
  (setf (gethash ref (memory-credentials-store provider)) value)
  (cordis:context-emit (cordis:service-ctx provider) 'credentials/reference-updated ref))

(defmethod credential-unset ((provider memory-credentials) ref)
  (when (remhash ref (memory-credentials-store provider))
    (cordis:context-emit (cordis:service-ctx provider) 'credentials/reference-updated ref)))

(defmethod credential-read-record ((provider memory-credentials) key)
  (gethash key (memory-credentials-records provider)))

(defmethod credential-describe-record ((provider memory-credentials) key)
  (let ((stored (gethash key (memory-credentials-records provider))))
    (if stored
        (list :configured t :kind (credential-record-kind stored) :writable t)
        (list :configured nil :writable t))))

(defmethod credential-list-records ((provider memory-credentials))
  (let ((entries '()))
    (maphash (lambda (key record)
               (push (list :key key :kind (credential-record-kind record)) entries))
             (memory-credentials-records provider))
    (coerce (nreverse entries) 'vector)))

(defmethod credential-modify-record ((provider memory-credentials) key mutate)
  "Read-decide-write under one lock; a NIL answer leaves the entry untouched."
  (let* ((current (gethash key (memory-credentials-records provider)))
         (next (funcall mutate current)))
    (if (null next)
        current
        (progn
          (setf (gethash key (memory-credentials-records provider)) next)
          (cordis:context-emit (cordis:service-ctx provider)
                               'credentials/record-updated key)
          next))))

(defmethod credential-delete-record ((provider memory-credentials) key)
  (when (remhash key (memory-credentials-records provider))
    (cordis:context-emit (cordis:service-ctx provider) 'credentials/record-updated key)))
