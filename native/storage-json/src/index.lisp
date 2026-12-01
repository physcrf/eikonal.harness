;;;; index.lisp --- the JSON storage backend as a native service
;;;;
;;;; Port of `src/index.ts'.
;;;;
;;;; One service with one job: create the backend the composition's root names,
;;;; serve the `kv' facet over a file tree under that root, register the backend
;;;; as `json' on the storage hub, and provide the lifecycle-only service key a
;;;; data form injects so it cannot activate before this backend registers.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no asynchrony
;;;;     `open', `openUnit', and `close' answer promises upstream.  Here a unit is
;;;;     opened and a backend is closed synchronously, so there is no `opening'
;;;;     map of in-flight opens to await and no `Promise.allSettled' drain.  The
;;;;     one guarantee the in-flight machinery carried — a unit is never handed
;;;;     out past `close' — still holds: an open completes before the caller can
;;;;     close, and `close' closes every unit it finds, so a unit obtained before
;;;;     a close signals CLOSED-ERROR on its next call.
;;;;   The facet is a class, not an object literal
;;;;     `kv' is an object with one member.  The hub spells a facet as a class
;;;;     plus `KV-OPEN-UNIT', so this backend subclasses `KV-FACET' and implements
;;;;     that one generic.
;;;;   The config requirement is a schema, and validated where the repo validates
;;;;     `Config' is `z.object({root: z.string().required()})'.  `:ROOT' has NO
;;;;     default on purpose — "a process.cwd() fallback would scatter unit files"
;;;;     — so the schema marks it required rather than giving it a NIL default,
;;;;     which would reject every config that omits it.
;;;;   Registration and provision keep the original's order and comment
;;;;     `ctx.effect' registers the backend and its disposer calls `unregister()'
;;;;     then `backend.close()'.  The registry's own disposer does not close the
;;;;     backend; this service unregisters first and closes after, so a consumer
;;;;     resolving the backend cannot see a closed one.
;;;;   `mkdir' is always #o700 for directories this backend creates
;;;;     Both the root and every per-record directory are created private,
;;;;     matching the original's `mode: 0o700'.
;;;;   The plugin tail is a native service
;;;;     `cordis:defplugin-class' with `:inject '(storage)' and a `CONFIG'
;;;;     validator becomes STORAGE-JSON-SERVICE, a plain
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE service.  The hub instance, the row's
;;;;     configuration, and the host's provide capability are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE validates the configuration, constructs the backend, registers
;;;;     it as `json', and provides the lifecycle-only service key, keeping every
;;;;     disposer; DEACTIVATE runs them in reverse.  The provide capability is a
;;;;     function, not a context, so this module names no Cordis lookup.

(in-package #:eikonal.harness.native.storage-json)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :root (schemastery:schema-required (schemastery:schema-string))))
  "The service's configuration shape: a required `:ROOT' directory.

No default is stated: a `process.cwd()' fallback would scatter unit files wherever
the process started, so an omitted root must fail rather than pick one.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for its configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer its resolved plist.

The plugin's `CONFIG' validator ran before activation; here ACTIVATE runs the same
schema before a single backend can be registered, so a row that omits the root is
refused rather than given a directory the caller never named."
  (multiple-value-bind (resolved issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    resolved))

;;; ---------------------------------------------------------------------------
;;; The backend and its facet
;;; ---------------------------------------------------------------------------

(defclass json-kv-facet (kv-facet)
  ((backend :initarg :backend :reader %facet-backend))
  (:documentation
   "The `kv' facet of one JSON backend.  Holds only its owning backend."))

(defclass json-storage-backend (storage-backend)
  ((root :initarg :root :reader json-storage-backend-root)
   (facet :initform nil :accessor %backend-facet)
   (open :initform (make-hash-table :test #'equal) :reader %open-units)
   (closed :initform nil :accessor %backend-closed-p))
  (:documentation
   "The JSON file-tree backend.  Owns one root directory and serves `kv'.

One live unit per unit name: `KV-OPEN-UNIT' reserves the name's slot, so a second
open without a close is refused.  `BACKEND-CLOSE' is idempotent and closes every
open unit."))

(defun make-json-storage-backend (root)
  "A JSON backend over the directory ROOT.

ROOT has no default; every unit file lands under it, so the deployment states it
explicitly."
  (make-instance 'json-storage-backend :root root))

(defmethod initialize-instance :after ((backend json-storage-backend) &key)
  (setf (%backend-facet backend) (make-instance 'json-kv-facet :backend backend)))

(defmethod backend-kv ((backend json-storage-backend))
  (%backend-facet backend))

(defun %open-unit (backend descriptor)
  "Materialize and open DESCRIPTOR's unit for BACKEND.

The root directory is created private; the two layouts differ in medium shape
only, so each opener owns its path convention under the shared root."
  (let ((root (json-storage-backend-root backend)))
    (ensure-directory-tree root #o700)
    (let ((on-close (lambda () (remhash (unit-descriptor-name descriptor) (%open-units backend)))))
      (if (eq (unit-descriptor-layout descriptor) :per-record)
          (open-per-record-unit descriptor root on-close)
          (open-single-unit descriptor root on-close)))))

(defmethod kv-open-unit ((facet json-kv-facet) descriptor)
  (let ((backend (%facet-backend facet)))
    (when (%backend-closed-p backend)
      (error 'closed-error))
    (unless (unit-name-p (unit-descriptor-name descriptor))
      (error 'malformed-medium-error :name (unit-descriptor-name descriptor)))
    (loop for table across (descriptor-tables-vector descriptor)
          unless (unit-name-p table)
            do (error 'malformed-medium-error :name (unit-descriptor-name descriptor)))
    (let ((name (unit-descriptor-name descriptor)))
      (when (nth-value 1 (gethash name (%open-units backend)))
        (error 'unit-already-open-error :name name))
      (let ((unit (%open-unit backend descriptor)))
        (setf (gethash name (%open-units backend)) unit)
        unit))))

(defmethod backend-close ((backend json-storage-backend))
  "Close every open unit and mark BACKEND closed.  Idempotent.

No open is ever in flight when this runs, because opening is synchronous; there
is nothing to drain, so the units are the whole story."
  (setf (%backend-closed-p backend) t)
  (let ((units '()))
    (maphash (lambda (name unit)
               (declare (ignore name))
               (push unit units))
             (%open-units backend))
    (dolist (unit units)
      (unit-close unit)))
  (values))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service storage-json-service
    (:documentation
     "The JSON file-tree backend as a native service.

HUB is the storage hub instance the backend registers on.  CONFIGURATION is the
row's own configuration plist, whose `:ROOT' is the directory every unit file
lands under.  PROVIDE is the host's provide capability: a function of `(KEY
VALUE)' answering the disposer that withdraws KEY, which is how the lifecycle-only
service key reaches a data form that injects it.

ACTIVATE validates the configuration first, then constructs the backend and
registers it as `json' on HUB, then provides the lifecycle-only key.  Every
disposer is kept — the registration's, whose cleanup unregisters and then closes
the backend, and the provide's — and DEACTIVATE runs them in reverse.")
  ((hub :initarg :hub :reader storage-json-service-hub)
   (configuration :initarg :configuration :initform nil
                  :reader storage-json-service-configuration)
   (provide :initarg :provide :reader storage-json-service-provide)
   (backend :initform nil :accessor storage-json-service-backend)
   (disposers :initform '() :accessor storage-json-service-disposers)))

(defmethod activate ((service storage-json-service))
  "Register the `json' backend on the storage hub and provide its lifecycle key.

The configuration is resolved before the backend exists, so an omitted root is
refused without registering anything.  The registration's disposer unregisters
first and closes the backend after, in that order, so a consumer that resolves the
backend cannot reach a closed one.  A failure after the registration rolls it
back, which keeps a failed ACTIVATE from leaving a half-mounted backend."
  (let* ((resolved (resolve-configuration
                    (storage-json-service-configuration service)))
         (backend (make-json-storage-backend (getf resolved :root)))
         (hub (storage-json-service-hub service))
         (disposers '()))
    (handler-case
        (progn
          (let ((unregister
                  (backend-registry-register
                   (storage-backend-registry hub) "json" backend)))
            ;; The registry's disposer removes the name but leaves the backend
            ;; open, because a registration is not a lifecycle.  This service
            ;; unregisters first and closes after, in that order, so a consumer
            ;; that resolves the backend cannot reach a closed one.
            (push (lambda ()
                    (funcall unregister)
                    (backend-close backend)
                    nil)
                  disposers))
          ;; Provided after the registration, so a data form that injects the
          ;; lifecycle key cannot activate before the backend is resolvable.
          (push (funcall (storage-json-service-provide service)
                         (storage-backend-service-key "json") backend)
                disposers)
          (setf (storage-json-service-backend service) backend
                (storage-json-service-disposers service) (nreverse disposers))
          service)
      (error (condition)
        (dolist (dispose disposers)
          (funcall dispose))
        (setf (storage-json-service-backend service) nil
              (storage-json-service-disposers service) '())
        (error condition)))))

(defmethod deactivate ((service storage-json-service))
  "Withdraw the lifecycle key and the backend registration, in reverse order.

The provide's disposer runs first, so no dependent can resolve a key naming a
backend that is about to close; the registration's cleanup then unregisters the
name and closes the backend.  Safe after a partial ACTIVATE, whose rollback leaves
the list empty."
  (dolist (dispose (reverse (storage-json-service-disposers service)))
    (funcall dispose))
  (setf (storage-json-service-backend service) nil
        (storage-json-service-disposers service) '())
  (values))
