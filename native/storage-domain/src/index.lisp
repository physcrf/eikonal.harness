;;;; index.lisp --- the domain facility, its native service, and the hub mount
;;;;
;;;; Port of packages/storage/storage-domain/src/index.ts.
;;;;
;;;; One service with one job: create one facility per configured backend route,
;;;; mount it on the storage hub as the `domain' form, and provide the service key
;;;; consumers reach it by.  Which backend serves which domain is decided here
;;;; rather than globally on the hub — `:backend' is the default route and
;;;; `:routes' overrides it per domain name.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:register-plugin' and the injected backend service keys become
;;;;     STORAGE-DOMAIN-SERVICE, a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
;;;;     The storage hub instance, the row's configuration, and the host's
;;;;     provide, emit, warn, and log-error capabilities are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'
;;;;     and this module names no Cordis symbol at all.  ACTIVATE validates the
;;;;     configuration, constructs the facility, mounts it on the hub, and
;;;;     provides the facility under +STORAGE-DOMAIN-SERVICE-NAME+, keeping every
;;;;     disposer; DEACTIVATE runs them in reverse.
;;;;   The dynamic backend injection is the row's order, not the service's
;;;;     `apply' read the routed backend names out of its config, mapped them to
;;;;     service keys, and injected those, so the form could not mount before
;;;;     every backend it could open over existed.  A native service takes the
;;;;     hub as an argument and mounts on ACTIVATE, so that ordering is the tree
;;;;     row's `:inject' list: the row names the hub and the backends it routes
;;;;     to, and the adapter starts it after them.
;;;;   The delivered config is a validated plist
;;;;     `Config' is a schemastery schema upstream and here; `:ROUTES' carries the
;;;;     `schema-default {}' the original states, and the empty object is the
;;;;     empty plist, so an omitted table is read exactly as an empty one — which
;;;;     is all the routes table ever needed.
;;;;   The facility's storage hub is a constructor argument
;;;;     `DomainFacility' read the hub with `ctx.get('storage')'.  MAKE-DOMAIN-FACILITY
;;;;     takes the hub instance, because a Common Lisp service reads its
;;;;     dependencies as arguments rather than from a bound `this'.
;;;;   The context is capabilities, not a context
;;;;     The facility emitted `domain/changed' and logged through the Cordis
;;;;     context.  It takes an EMIT function, a WARN function, and a LOG-ERROR
;;;;     function instead, so the composition root decides where diagnostics go.
;;;;   The invariant companion is not ported
;;;;     `invariant.ts' is the only consumer of the facility's `get', which is
;;;;     kept here as the diagnostic surface it is documented to be.
;;;;   The source package's generic accessors are specialized on this class
;;;;     The source package owns DOMAIN-NAME, DOMAIN-TABLE, DOMAIN-GLOBAL,
;;;;     DOMAIN-CLOSE, DOMAIN-GLOBAL-GET, and DOMAIN-GLOBAL-SET as generic
;;;;     functions, and a consumer that has not switched its imports yet calls
;;;;     those symbols.  They are specialized on this package's classes at the
;;;;     end of this file, so a consumer that still imports the source package
;;;;     keeps working on the object the tree provides.  The KV table operations
;;;;     need no bridge — their symbols are the storage hub's own, so the methods
;;;;     here attach to the very generic the source package exports — and
;;;;     DOMAIN-FACILITY-OPEN is a plain function upstream, so it has no generic
;;;;     to specialize and that consumer updates its import instead.
;;;;   The plugin function symbol was STORAGE-DOMAIN-PLUGIN; the service is
;;;;     STORAGE-DOMAIN-SERVICE
;;;;     The original exports `apply' and the plugin name `'storage-domain''.
;;;;     EIKONAL.HARNESS.NATIVE.STORAGE-PROTOCOL already exports STORAGE-DOMAIN as
;;;;     its own accessor for the mounted domain form, and one exported symbol
;;;;     cannot be both that accessor and this service.  The native service
;;;;     therefore keeps the `-service' suffix, while
;;;;     +STORAGE-DOMAIN-SERVICE-NAME+ stays the protocol's own `storage-domain'
;;;;     symbol — the key the old plugin provided the facility under, so a consumer
;;;;     that switches imports keeps resolving the facility.

(in-package #:eikonal.harness.native.storage-domain)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +storage-domain-service-name+ 'storage-domain
  :test #'eq
  :documentation
  "The name the mounted facility is provided under, as a context key.

The original provides the string `'storageDomain''.  A context resolves a service
by whatever key it was provided under and compares with EQUAL, so this is one
exported constant every consumer imports rather than one string each spells.

The symbol itself is the hub's, inherited through `:use': EIKONAL.HARNESS.STORAGE.STORAGE
exports STORAGE-DOMAIN as its reading of the hub's `storage.domain' getter, and a
context key is just a symbol.  Consumers that switch imports from the source
package to this one therefore resolve the same key.")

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
  "The service's configuration shape: a default backend, plus per-domain routes.

`:BACKEND' has no default on purpose — there is no universally correct medium, so
a deployment states the one every unrouted domain opens over.  `:ROUTES' maps a
domain name to a backend name and is read as an empty table when omitted.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for its configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-config (configuration)
  "Validate CONFIGURATION and answer its resolved plist.

ACTIVATE runs this before a facility exists, so a row that omits the default
backend is refused rather than mounting a form that could not open a domain."
  (multiple-value-bind (resolved issues) (validate-config configuration)
    (when issues
      (error 'schemastery:validation-error
             :message (format nil "invalid storage-domain configuration: ~s" issues)))
    resolved))

;;; ---------------------------------------------------------------------------
;;; The facility
;;; ---------------------------------------------------------------------------

(defclass domain-facility ()
  ((hub :initarg :hub :reader %facility-hub)
   (config :initarg :config :reader %facility-config)
   (emit :initarg :emit :reader %facility-emit)
   (warn :initarg :warn :initform (lambda (&rest arguments)
                                    (declare (ignore arguments))
                                    (values))
         :reader %facility-warn)
   (log-error :initarg :log-error :initform (lambda (&rest arguments)
                                              (declare (ignore arguments))
                                              (values))
              :reader %facility-log-error)
   (domains :initform (make-hash-table :test #'equal) :reader %facility-domains)
   (reserved :initform (make-hash-table :test #'equal) :reader %facility-reserved))
  (:documentation
   "The mounted `domain' data form: opens declared domains over routed backends.

One facility owns the open-domain table and enforces single-open per domain name.
A name is reserved for the whole of an open, so a second open of a name that is
already open fails loud instead of taking over the first.  Lifecycle belongs to
the caller: the handle answered by DOMAIN-FACILITY-OPEN is the caller's to close,
and DOMAIN-FACILITY-CLOSE-ALL is the unmount path for domains the caller never
closed.

HUB is the storage hub whose registry every route resolves through.  EMIT is the
host's event capability, `(NAME PAYLOAD)'; WARN and LOG-ERROR are the host's
diagnostic capabilities, `(CONTROL &REST ARGS)'."))

(defun make-domain-facility (hub config &key emit warn log-error)
  "A facility serving CONFIG over the backends registered on HUB.

CONFIG is a validated service config — a plist with `:backend' and an optional
`:routes' table — or a raw one with the same shape, which is what a caller
building a facility directly rather than through the service passes.  EMIT is
required; WARN and LOG-ERROR default to no-ops, which is the composition's choice
to make."
  (make-instance 'domain-facility
                 :hub hub
                 :config config
                 :emit emit
                 :warn (or warn (lambda (&rest arguments)
                                  (declare (ignore arguments))
                                  (values)))
                 :log-error (or log-error (lambda (&rest arguments)
                                            (declare (ignore arguments))
                                            (values)))))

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
                              (funcall (%facility-log-error facility)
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
                     :emit (%facility-emit facility)
                     :warn (%facility-warn facility)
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
         (hub (%facility-hub facility))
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
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service storage-domain-service
    (:documentation
     "The storage domain data form as a native service.

HUB is the storage hub instance the facility mounts on and resolves every route
through.  CONFIGURATION is the row's own configuration plist, whose `:BACKEND' is
the default route and whose `:ROUTES' overrides it per domain name.  PROVIDE is
the host's provide capability — a function of `(KEY VALUE)' answering the
disposer that withdraws KEY — and is how the mounted facility reaches a consumer
that resolves +STORAGE-DOMAIN-SERVICE-NAME+.  EMIT is the host's event
capability, `(NAME PAYLOAD)', through which `domain/changed' is dispatched; WARN
and LOG-ERROR are the host's diagnostic capabilities.

ACTIVATE validates the configuration first, constructs the facility, mounts it on
the hub as the `domain' form, and provides it under the service key, keeping every
disposer.  DEACTIVATE runs them in reverse: the key is withdrawn first, then the
domains a consumer left open are closed, then the form is unmounted.  Closing
before unmounting matters because closing drains writes that still emit
`domain/changed' and those emissions are resolved through the hub.")
  ((hub :initarg :hub :reader storage-domain-service-hub)
   (configuration :initarg :configuration :initform nil
                  :reader storage-domain-service-configuration)
   (provide :initarg :provide :initform nil
            :reader storage-domain-service-provide)
   (emit :initarg :emit :reader storage-domain-service-emit)
   (warn :initarg :warn :initform nil :reader storage-domain-service-warn)
   (log-error :initarg :log-error :initform nil
              :reader storage-domain-service-log-error)
   (facility :initform nil :accessor storage-domain-service-facility)
   (disposers :initform '() :accessor storage-domain-service-disposers)))

(defun %mount-disposer (facility)
  "The disposer that closes every domain FACILITY still holds open."
  (lambda ()
    (domain-facility-close-all facility)
    nil))

(defmethod activate ((service storage-domain-service))
  "Mount the domain form on the hub and provide the facility under its key.

The configuration is resolved before a facility exists, so a malformed route
policy leaves the hub untouched.  Every disposer is kept in registration order
and DEACTIVATE reverses it, which is what runs the close before the unmount.  A
failure after a partial mount rolls back through DEACTIVATE, so a failed start
never leaves a half-mounted form or a stale key."
  (let* ((config (resolve-config
                  (storage-domain-service-configuration service)))
         (facility (make-domain-facility
                    (storage-domain-service-hub service)
                    config
                    :emit (storage-domain-service-emit service)
                    :warn (storage-domain-service-warn service)
                    :log-error (storage-domain-service-log-error service)))
         (disposers '()))
    (setf (storage-domain-service-facility service) facility)
    (handler-case
        (progn
          (push (storage-mount-form (storage-domain-service-hub service)
                                    :domain facility)
                disposers)
          ;; Stored after the unmount because DEACTIVATE reverses the list: the
          ;; domains are closed before the form they emit through is withdrawn.
          (push (%mount-disposer facility) disposers)
          (when (storage-domain-service-provide service)
            (push (funcall (storage-domain-service-provide service)
                           +storage-domain-service-name+ facility)
                  disposers))
          (setf (storage-domain-service-disposers service) (nreverse disposers))
          service)
      (error (condition)
        (setf (storage-domain-service-disposers service) (nreverse disposers))
        (deactivate service)
        (error condition)))))

(defmethod deactivate ((service storage-domain-service))
  "Withdraw the facility key, close its open domains, and unmount the form.

The provide's disposer runs first, so a dependent cannot resolve a facility that
is about to be torn down; closing then drains any write that still emits
`domain/changed', and only then is the form removed from the hub.  Safe after a
partial ACTIVATE: a missing facility or an already-unmounted form is harmless."
  (dolist (dispose (reverse (storage-domain-service-disposers service)))
    (funcall dispose))
  (setf (storage-domain-service-disposers service) '()
        (storage-domain-service-facility service) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The source package's DOMAIN-NAME, DOMAIN-TABLE, DOMAIN-GLOBAL, DOMAIN-CLOSE,
;;; DOMAIN-GLOBAL-GET, and DOMAIN-GLOBAL-SET are generic functions it owns, and a
;;; consumer that has not switched its imports yet calls those symbols.  The KV
;;; table operations need no bridge: their symbols are the storage hub's own, so
;;; the methods above attach to the very generic the source package exports.
;;;
;;; Every accessor here delegates to this package's function of the same name, so
;;; the two spellings see one object.  The bridge goes away with the source
;;; package; a consumer that resolves the facility through this package's
;;; STORAGE-DOMAIN-SERVICE and opens it with DOMAIN-FACILITY-OPEN is already
;;; native, and `domain-facility-open' itself is a plain function upstream, so it
;;; has no generic to specialize (that consumer updates its import instead).

(defmethod eikonal.harness.storage.storage-domain:domain-name ((domain domain))
  "The source accessor on a native domain: DOMAIN-NAME of DOMAIN."
  (domain-name domain))

(defmethod eikonal.harness.storage.storage-domain:domain-table ((domain domain) name)
  "The source accessor on a native domain: DOMAIN-TABLE of DOMAIN and NAME."
  (domain-table domain name))

(defmethod eikonal.harness.storage.storage-domain:domain-global ((domain domain))
  "The source accessor on a native domain: DOMAIN-GLOBAL of DOMAIN."
  (domain-global domain))

(defmethod eikonal.harness.storage.storage-domain:domain-close ((domain domain))
  "The source accessor on a native domain: DOMAIN-CLOSE of DOMAIN."
  (domain-close domain))

(defmethod eikonal.harness.storage.storage-domain:domain-global-get
    ((global domain-global-handle))
  "The source accessor on a native global handle: its current value."
  (domain-global-get global))

(defmethod eikonal.harness.storage.storage-domain:domain-global-set
    ((global domain-global-handle) value)
  "The source accessor on a native global handle: write VALUE durably."
  (domain-global-set global value))
