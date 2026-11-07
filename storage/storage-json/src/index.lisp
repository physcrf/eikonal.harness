;;;; index.lisp --- the JSON storage backend and its Cordis plugin
;;;;
;;;; Port of `src/index.ts'.
;;;;
;;;; One plugin with one job: create the backend the composition's root names,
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
;;;;     backend; this plugin unregisters first and closes after, so a consumer
;;;;     resolving the backend cannot see a closed one.
;;;;   `mkdir' is always #o700 for directories this backend creates
;;;;     Both the root and every per-record directory are created private,
;;;;     matching the original's `mode: 0o700'.

(in-package #:eikonal.harness.storage.storage-json)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :root (schemastery:schema-required (schemastery:schema-string))))
  "The plugin's configuration shape: a required `:ROOT' directory.

No default is stated: a `process.cwd()' fallback would scatter unit files wherever
the process started, so an omitted root must fail rather than pick one.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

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
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class storage-json () ()
  :inject '(storage)
  :config #'validate-config)

(defmethod cordis:activate ((plugin storage-json) scope)
  "Register the `json' backend on the storage hub.

CONFIG's root is the directory every unit file lands under.  The backend is
registered on the hub's named-backend table inside an effect, so unloading the
plugin removes the registration; the lifecycle-only service key is provided so a
data form injecting it cannot activate before this backend registers."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (config (cordis:lifecycle-plugin-config plugin))
         (backend (make-json-storage-backend (getf config :root)))
         (hub (cordis:context-get ctx 'storage)))
    (cordis:context-effect
     ctx
     (lambda ()
       (let ((unregister
               (backend-registry-register (storage-backend-registry hub) "json" backend)))
         ;; The registry's disposer removes the name but leaves the backend open,
         ;; because a registration is not a lifecycle.  This plugin unregisters
         ;; first and closes after, in that order, so a consumer that resolves the
         ;; backend cannot reach a closed one.
         (lambda ()
           (funcall unregister)
           (backend-close backend)
           nil)))
     "storage-json backend registration")
    (cordis:context-provide ctx (storage-backend-service-key "json") backend)
    nil))
