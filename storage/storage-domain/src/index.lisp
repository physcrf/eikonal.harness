;;;; index.lisp --- the domain facility, its plugin, and the hub mount
;;;;
;;;; Port of packages/storage/storage-domain/src/index.ts.
;;;;
;;;; One plugin with one job: create one facility per routed backend set, mount
;;;; it on the storage hub as the `domain' form, and provide the service key
;;;; consumers reach it by.  Which backend serves which domain is decided here
;;;; rather than globally on the hub — `:backend' is the default route and
;;;; `:routes' overrides it per domain name.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin's dynamic injection is nested `CONTEXT-INJECT'
;;;;     `apply' reads the backend names out of its config, maps them to service
;;;;     keys, and injects those.  So does this: the plugin itself declares the
;;;;     hub as its only dependency and the backend keys are injected inside its
;;;;     body, which keeps a form from mounting before the backends it routes to
;;;;     exist.
;;;;   The delivered config is a validated plist
;;;;     `Config' is a schemastery schema upstream and here; `:ROUTES' carries the
;;;;     `schema-default {}' the original states, and the empty object is the
;;;;     empty plist, so an omitted table is read exactly as an empty one — which
;;;;     is all the routes table ever needed.
;;;;   The facility's `ctx' is passed in rather than reached from the origin
;;;;     `DomainFacility' becomes MAKE-DOMAIN-FACILITY with a context argument,
;;;;     because a Common Lisp service reads its context through a slot rather
;;;;     than from a bound `this'.
;;;;   The invariant companion is not ported
;;;;     `invariant.ts' is the only consumer of the facility's `get', which is
;;;;     kept here as the diagnostic surface it is documented to be.
;;;;   The plugin function symbol is STORAGE-DOMAIN-PLUGIN while the name stays
;;;;     The original exports `apply' and the plugin name `'storage-domain''.
;;;;     EIKONAL.HARNESS.STORAGE.STORAGE already exports STORAGE-DOMAIN as its own accessor
;;;;     for the mounted domain form, and one exported symbol cannot be both that
;;;;     accessor and this plugin: a package that used both systems would be
;;;;     refused at DEFPACKAGE time, and a DEFPLUGIN over the name would redefine
;;;;     the hub's generic outright.  The function therefore keeps the `-plugin'
;;;;     suffix, and the registration states the upstream plugin name explicitly,
;;;;     so a configuration row still spells `storage-domain'.

(in-package #:eikonal.harness.storage.storage-domain)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(defconstant +storage-domain-service-name+ 'storage-domain
  "The name the mounted facility is provided under, as a context key.

The original provides the string `'storageDomain''.  A context resolves a service
by whatever key it was provided under and compares with EQUAL, so this is one
exported constant every consumer imports rather than one string each spells.

The symbol itself is the hub's, inherited through `:use': EIKONAL.HARNESS.STORAGE.STORAGE
exports STORAGE-DOMAIN as its reading of the hub's `storage.domain' getter, and a
context key is just a symbol.  What this package must not do is export a *second*
symbol of that name — see STORAGE-DOMAIN-PLUGIN's comment in `index.lisp'.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :backend (schemastery:schema-required (schemastery:schema-string))
         :routes (schemastery:schema-default
                  (schemastery:schema-dict (schemastery:schema-string)
                                           (schemastery:schema-string))
                  '())))
  "The plugin's configuration shape: a default backend, plus per-domain routes.

`:BACKEND' has no default on purpose — there is no universally correct medium, so
a deployment states the one every unrouted domain opens over.  `:ROUTES' maps a
domain name to a backend name and is read as an empty table when omitted.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The facility
;;; ---------------------------------------------------------------------------

(defclass domain-facility ()
  ((ctx :initarg :ctx :reader %facility-ctx)
   (config :initarg :config :reader %facility-config)
   (domains :initform (make-hash-table :test #'equal) :reader %facility-domains)
   (reserved :initform (make-hash-table :test #'equal) :reader %facility-reserved))
  (:documentation
   "The mounted `domain' data form: opens declared domains over routed backends.

One facility owns the open-domain table and enforces single-open per domain name.
A name is reserved for the whole of an open, so a second open of a name that is
already open fails loud instead of taking over the first.  Lifecycle belongs to
the caller: the handle answered by DOMAIN-FACILITY-OPEN is the caller's to close,
and DOMAIN-FACILITY-CLOSE-ALL is the unmount path for domains the caller never
closed."))

(defun make-domain-facility (ctx config)
  "A facility serving CONFIG over the backends reachable from CTX.

CONFIG is a validated plugin config — a plist with `:backend' and an optional
`:routes' table — or a raw one with the same shape, which is what a caller
building a facility directly rather than through the plugin passes."
  (make-instance 'domain-facility :ctx ctx :config config))

(defun %facility-route (facility name)
  "The backend registry name FACILITY routes domain NAME to.

The per-domain table wins over the default; an unrouted name falls back to it."
  (let* ((config (%facility-config facility))
         (routes (getf config :routes)))
    (or (and routes (cosmokit:plist-value routes name))
        (getf config :backend))))

(defun %parse-stored-value (domain table key parse)
  "Run PARSE and answer its value, or signal DOMAIN-INVALID-RECORD-ERROR.

PARSE is a thunk so that the schema is only resolved when the value is read.  The
refusal carries DOMAIN, TABLE, and KEY, which is the location a diagnostic needs,
and the validation failure itself as its cause."
  (handler-case (funcall parse)
    (error (condition)
      (error 'domain-invalid-record-error
             :domain domain :table table :key key :cause condition))))

(defun %load-domain (facility spec unit)
  "Build the domain for SPEC from UNIT's stored snapshot.

Every stored record is validated against its table's schema, and a record the
policy says is disposable derived data is backed up and skipped — but only when
the unit can move a document aside, the hub's own reading of `backupRecord'
answering NIL.  The global slot always rejects: it is not per-record data and no
document of its own exists to move."
  (let* ((name (getf spec :name))
         (tables (getf spec :tables))
         (snapshot (unit-load-all unit))
         (snapshot-tables (getf snapshot :tables))
         (records (make-hash-table :test #'equal)))
    (loop for (table declaration) on tables by #'cddr
          do (let ((record-map (make-hash-table :test #'equal))
                   (stored (cosmokit:plist-value snapshot-tables table)))
               (loop for (key raw) on stored by #'cddr
                     do (handler-case
                            (setf (gethash key record-map)
                                  (%parse-stored-value
                                   name table key
                                   (lambda ()
                                     (schemastery:schema-resolve
                                      raw (domain-table-schema declaration)))))
                          (domain-invalid-record-error (condition)
                            (let ((moved (and (eq (getf spec :invalid-records)
                                                  :backup-and-skip)
                                              (unit-backup-record unit table key))))
                              (unless moved
                                (error condition))
                              (cordis:logger-error
                               (cordis:context-logger (%facility-ctx facility))
                               "domain '~a': stored record '~a' in table '~a' failed schema validation; moved to '~a' and treated as absent. Cause: ~a"
                               name key table moved (domain-error-cause condition))))))
               (setf (gethash table records) record-map)))
    ;; A null stored global means "never written": the spec's `initial' is served
    ;; without materializing it, and the first set is what writes.
    (let* ((global (getf spec :global))
           (global-value
             (when global
               (let ((stored (getf snapshot :global)))
                 (if (json-null-p stored)
                     (getf global :initial)
                     (%parse-stored-value
                      name "" ""
                      (lambda ()
                        (schemastery:schema-resolve stored (getf global :schema)))))))))
      (make-instance 'domain
                     :ctx (%facility-ctx facility)
                     :name name
                     :unit unit
                     :records records
                     :global-value global-value
                     :has-global (not (null global))
                     :on-closed (lambda ()
                                  (remhash name (%facility-domains facility))
                                  (remhash name (%facility-reserved facility)))))))

(defun %open-over-backend (facility spec)
  "Open SPEC's unit and build its domain, releasing the unit on any failure."
  (let* ((name (getf spec :name))
         (backend-name (%facility-route facility name))
         (hub (cordis:context-get (%facility-ctx facility) 'storage))
         (backend (backend-registry-get (storage-backend-registry hub) backend-name))
         (facet (backend-kv backend)))
    (unless facet
      (error 'domain-facet-unsupported-error :domain name :backend backend-name))
    (let ((unit (kv-open-unit facet (domain-descriptor spec))))
      (handler-case
          (let ((domain (%load-domain facility spec unit)))
            (setf (gethash name (%facility-domains facility)) domain)
            domain)
        (error (condition)
          (unit-close unit)
          (error condition))))))

(defun domain-facility-open (facility spec)
  "Open SPEC's domain on FACILITY and answer the caller's handle.

Steps, each failing the whole call: reject a name that is already open; resolve
the backend route, where an unregistered target passes through the hub's own
`backend-not-found'; require that backend's `kv' facet; open the unit projected
from the spec, where the backend's version and medium refusals pass through;
validate every stored record against its schema; then construct the domain.

Lifecycle belongs to the caller — the facility ties the domain to no consumer.
A name that fails to open is released, so a later attempt can take it."
  (let* ((name (getf spec :name))
         (reserved (%facility-reserved facility)))
    (when (nth-value 1 (gethash name reserved))
      (error 'domain-already-open-error :name name))
    (setf (gethash name reserved) t)
    (handler-case (%open-over-backend facility spec)
      (error (condition)
        (remhash name reserved)
        (error condition)))))

(defun domain-facility-get (facility name)
  "The open domain runtime FACILITY holds under NAME, or NIL.

The untyped diagnostic surface: a typed consumer keeps the handle it was answered
when it opened the domain."
  (gethash name (%facility-domains facility)))

(defun domain-facility-close-all (facility)
  "Close every domain still open on FACILITY.

The unmount path for a consumer that never closed its own domain.  Closing is
idempotent, so double-closing is harmless, and the open table is read into a list
first because each close removes its own entry from it."
  (let ((domains '()))
    (maphash (lambda (name domain)
               (declare (ignore name))
               (push domain domains))
             (%facility-domains facility))
    (dolist (domain domains)
      (domain-close domain)))
  (values))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun storage-domain-plugin (ctx config)
  "Mount the domain data form on the storage hub.

The backends this deployment routes to are injected first, so the form cannot
mount, and no consumer can reach it, before every backend it could open over
exists.  The form is mounted inside an effect whose disposer closes the domains a
consumer left open and then unmounts — in that order, because closing drains
writes that still emit `domain/changed' and those emissions are resolved through
the hub."
  (let* ((names (remove-duplicates
                 (cons (getf config :backend)
                       (loop for (name backend) on (getf config :routes) by #'cddr
                             collect backend))
                 :test #'equal))
         (services (mapcar #'storage-backend-service-key names)))
    (cordis:context-inject
     ctx services
     (lambda (domain-ctx domain-config)
       (declare (ignore domain-config))
       (let ((facility (make-domain-facility domain-ctx config)))
         (cordis:context-effect
          domain-ctx
          (lambda ()
            (let ((unmount (storage-mount-form (cordis:context-get domain-ctx 'storage)
                                               :domain facility)))
              (lambda ()
                (domain-facility-close-all facility)
                (funcall unmount)
                nil)))
          "storage-domain form mount")
         (cordis:context-provide domain-ctx +storage-domain-service-name+ facility))))
    nil))

;; Registered by hand rather than with DEFPLUGIN's own name: the registered name
;; has to be the upstream `storage-domain', which is the one symbol this package
;; cannot spell as a function.  See the file header.
(cordis:register-plugin
 'storage-domain-plugin
 (cordis:make-plugin-spec :name "storage-domain"
                          :callback #'storage-domain-plugin
                          :invoke #'storage-domain-plugin
                          :inject '(storage)
                          :config #'validate-config))
