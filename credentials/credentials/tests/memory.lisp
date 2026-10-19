;;;; memory.lisp --- the in-memory provider fixture
;;;;
;;;; Port of `tests/memory.ts`: the smallest real subclass of the service
;;;; definition, used by the seam's own suite in place of a file- or
;;;; network-backed provider.  It lives in tests/ because production providers
;;;; live in their own packages.
;;;;
;;;; One difference from the original: the seed map is the plugin configuration
;;;; rather than a constructor argument, because a Common Lisp service is
;;;; constructed by the framework from the config its fiber resolved.

(in-package #:eikonal.harness.credentials.credentials/tests)

(cordis:defservice memory-credentials (credentials)
    ((store :initform (make-hash-table :test #'equal)
            :accessor memory-credentials-store)
     (records :initform (make-hash-table :test #'equal)
              :accessor memory-credentials-records))
  :documentation
  "In-memory credentials provider: one always-writable `memory` source.

The plugin configuration is the seed map, a plist keyed by reference.  Records
are kept in a second table, so the two key spaces stay as separate here as they
are in the seam.")

(defmethod initialize-instance :after ((provider memory-credentials)
                                       &key &allow-other-keys)
  "Seed the store from the configuration."
  (loop for (ref value) on (cordis:service-config provider) by #'cddr
        do (setf (gethash ref (memory-credentials-store provider)) value)))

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
