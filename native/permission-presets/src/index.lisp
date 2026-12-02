;;;; index.lisp --- user-facing permission presets over two independent knobs
;;;;
;;;; Port of `packages/interaction/permission-presets/src/index.ts', with the
;;;; plugin tail replaced by a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
;;;;
;;;; A switch records the selected preset as durable, log-only user intent, then
;;;; writes the CHANGED knobs through their canonical setters.  Execution, prompt
;;;; narration, and replay keep reading their own knob folds, so this module owns
;;;; no behaviour of its own beyond the fold that turns those knobs into a preset
;;;; name.  The read side is a process-level catalog plus the `permissions'
;;;; session projection, whose served value is only the effective current value;
;;;; the write side is the `/permission' command.  An Auto review integration may
;;;; publish one fixed, current-session-only preset behind a synchronous
;;;; admission check, while the configured settings default stays limited to the
;;;; configured table.
;;;;
;;;; Differences from the original (besides the native lifecycle):
;;;;
;;;;   The dependencies are constructor arguments
;;;;     The source's DEFSERVICE injected `shell', `approval', `sessions', and
;;;;     `sessionProjections' and reached `settings' and `commands' through two
;;;;     optional CONTEXT-INJECT children.  Here SHELL, APPROVAL, SESSIONS,
;;;;     PROJECTIONS, SETTINGS, and COMMANDS are `:initarg's, so no body resolves
;;;;     a service through `cordis:context-get'.  CONTEXT is the registration
;;;;     context that owns the event listeners, the settings section, and the
;;;;     command registration.  SETTINGS and COMMANDS are optional, exactly as
;;;;     their injection children were.
;;;;
;;;;   Registration happens in ACTIVATE, not construction
;;;;     The source registered the projection and the listeners in
;;;;     INITIALIZE-INSTANCE and mounted the two optional children through
;;;;     CONTEXT-INJECT.  A native service stores every disposer and DEACTIVATE
;;;;     runs them in reverse, so ACTIVATE keeps the settings injection fiber,
;;;;     the projection handle, the `agent/created' listener, and the command
;;;;     injection fiber; DEACTIVATE withdraws them in reverse.  Construction
;;;;     still validates the table, refuses the reserved names and the
;;;;     unconfined executor, and resolves the new-session default, so an
;;;;     unusable deployment fails before anything is registered.
;;;;
;;;;   The protocol is a set of generics
;;;;     The source functions are plain functions.  Every native protocol member
;;;;     is a generic function with one method on this class, so a consumer can
;;;;     dispatch the service it holds without a package-specific entry point.
;;;;     The class specializes CORDIS:SERVICE-CTX, which is the registration
;;;;     context the optional children and the catalog event are owned by.
;;;;
;;;;   The optional children install through an injection fiber
;;;;     SETTINGS-INSTALL-SECTION and COMMAND-RUNTIME-REGISTER register effects
;;;;     on the context they are handed, so each is installed on a dedicated
;;;;     CONTEXT-INJECT child and that fiber is the disposer.  The instance is
;;;;     still the constructor argument; the injection is only the effect owner,
;;;;     never a service lookup.
;;;;
;;;;   The catalog notification is dispatched in parallel mode
;;;;     The original reaches into the event bus, walks `emit' listeners by hand,
;;;;     and contains each failure so one bad observer cannot silence the rest.
;;;;     This port's public bus offers per-listener containment as
;;;;     CORDIS:CONTEXT-PARALLEL, which runs every listener and aggregates the
;;;;     failures; the aggregation is then logged one warning per failure.  The
;;;;     event name and every listener's invocation are unchanged; only the
;;;;     `internal/dispatch' diagnostic mode differs (`:PARALLEL' rather than
;;;;     `:EMIT'), which is diagnostic metadata.
;;;;
;;;;   Refusals are named conditions
;;;;     The original's eight plain `Error's are classes on the module root, so a
;;;;     caller catches a type rather than matching a message.  See ERRORS.LISP.

(in-package #:eikonal.harness.native.permission-presets)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +permission-presets-service-name+ 'permission-presets
  "The name the service registers under, as a context key.

Upstream spells the binding `permissionPresets'; a service is resolved by the key
it was provided under, and EQUAL keeps a symbol and a string apart, so the name is
one exported symbol rather than one string each caller spells.")

(alexandria:define-constant +permission-presets-inject+
    (list +shell-service-name+
          +approval-service-name+
          +sessions-service-name+
          +session-projections-service-name+)
  :test #'equalp
  :documentation "The services the plugin requires, in the original's own order.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.  The settings provider and the command registry are NOT
here — both are optional children the constructor waits for through
CONTEXT-INJECT.")

(alexandria:define-constant +custom-preset+ "custom"
  :test #'equalp
  :documentation "The derived value returned when the effective knobs match no available preset.

A client may show it as the current value, but it is never a switch target and
never an event payload.")

(alexandria:define-constant +auto-preset+ "auto"
  :test #'equalp
  :documentation "The canonical identity of the experimental per-call review preset.")

(alexandria:define-constant +auto-preset-spec+
    (list :sandbox :danger-full-access :approval :never)
  :test #'equalp
  :documentation "The fixed execution bundle the live Auto integration publishes.")

(alexandria:define-constant +permissions-state-version+ 2
  :test #'equalp
  :documentation "The persisted-cache invalidation version of the `permissions' unit.")

(alexandria:define-constant +permission-settings-namespace+ "permission"
  :test #'equalp
  :documentation "The settings namespace carrying the default for future sessions.")

(alexandria:define-constant +permissions-projection-key+ "permissions"
  :test #'equalp
  :documentation "The session-projection key the permission overrides fold into.

A string, because it is the key this unit's served value and its checkpoint row
carry on the wire and in the durable projection cache.")

(alexandria:define-constant +whitespace+
    '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters the command trims off its raw input.")

(defconstant +catalog-changed-event+ 'permission-presets/catalog-changed
  "The payload-free event a client subscribes to before re-reading the catalog.

A constant rather than a spelling each side writes, because a Common Lisp event
name is one symbol: two packages spelling it intern two different symbols.")

;;; ---------------------------------------------------------------------------
;;; One preset's bundle
;;; ---------------------------------------------------------------------------
;;; A bundle is a plist, not a struct: it is the shape SCHEMASTERY validates, the
;;; shape the table stores, and the shape the readers answer — the same
;;; plist-vocabulary convention EIKONAL.HARNESS.FS.FS's FS-TARGET-* readers follow.

(defclass preset-spec ()
  ((sandbox :initarg :sandbox :reader %preset-spec-sandbox)
   (approval :initarg :approval :reader %preset-spec-approval)
   (name :initarg :name :initform nil :reader %preset-spec-name)
   (description :initarg :description :initform nil :reader %preset-spec-description))
  (:documentation
   "One preset's sandbox/approval bundle and its optional client presentation.

The settings schema still validates and stores the wire plist; this object is the
view the service's catalog and apply paths read, so a spec's fields are named
rather than looked up by keyword."))

(defun preset-spec-p (value)
  "Whether VALUE is a PRESET-SPEC."
  (typep value 'preset-spec))

(defun make-preset-spec (&key sandbox approval name description)
  "Build one preset's sandbox/approval bundle with its optional client presentation."
  (make-instance 'preset-spec :sandbox sandbox :approval approval
                              :name name :description description))

(defun ensure-preset-spec (spec)
  "Read SPEC (object or wire plist) into a PRESET-SPEC."
  (if (preset-spec-p spec)
      spec
      (make-preset-spec :sandbox (getf spec :sandbox)
                        :approval (getf spec :approval)
                        :name (getf spec :name)
                        :description (getf spec :description))))

(defgeneric preset-spec-sandbox (spec)
  (:documentation "The `sandbox/mode' value SPEC writes through.")
  (:method ((spec preset-spec)) (%preset-spec-sandbox spec))
  (:method (spec) (getf spec :sandbox)))

(defgeneric preset-spec-approval (spec)
  (:documentation "The `approval/policy' value SPEC writes through.")
  (:method ((spec preset-spec)) (%preset-spec-approval spec))
  (:method (spec) (getf spec :approval)))

(defgeneric preset-spec-name (spec)
  (:documentation "The display label a client shows for SPEC, or NIL when it states none.")
  (:method ((spec preset-spec)) (%preset-spec-name spec))
  (:method (spec) (getf spec :name)))

(defgeneric preset-spec-description (spec)
  (:documentation "One user-facing sentence on what SPEC means, or NIL when it states none.")
  (:method ((spec preset-spec)) (%preset-spec-description spec))
  (:method (spec) (getf spec :description)))

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------
;;; The schema is this package's own shape, and the defaults are the shipped
;;; table the source suite asserts.

(defparameter +sandbox-mode-schema+
  (schemastery:schema-union
   (mapcar (lambda (mode) (schemastery:schema-const mode)) +sandbox-modes+))
  "The closed sandbox-mode vocabulary as a schema.")

(defparameter +approval-policy-schema+
  (schemastery:schema-union
   (mapcar (lambda (policy) (schemastery:schema-const policy)) +approval-policies+))
  "The closed approval-policy vocabulary as a schema.")

(defparameter +preset-spec-schema+
  (schemastery:schema-object
   (list :sandbox (schemastery:schema-required +sandbox-mode-schema+)
         :approval (schemastery:schema-required +approval-policy-schema+)
         :name (schemastery:schema-string)
         :description (schemastery:schema-string)))
  "One preset's configured shape: both knobs required, both labels optional.")

(alexandria:define-constant +default-presets+
    (list "workspace-write"
          (list :sandbox :workspace-write :approval :ask :name "workspace-write"
                :description "Write inside the workspace and permitted temporary directories; wider retries require approval.")
          "danger-full-access"
          (list :sandbox :danger-full-access :approval :never :name "danger-full-access"
                :description "Full file access without approval prompts."))
  :test #'equalp
  :documentation "The shipped preset table: `workspace-write' (`workspace-write' + `ask')
and `danger-full-access' (`danger-full-access' + `never').

The names `custom' and `auto' are reserved for derived state and the Auto review
integration respectively, and the constructor refuses a table that uses either.")

(defparameter +presets-schema+
  (schemastery:schema-default
   (schemastery:schema-dict +preset-spec-schema+ (schemastery:schema-is 'string))
   +default-presets+)
  "The preset table as a schema: a string-keyed map of preset specs, defaulted
wholesale, because a deployment that says nothing gets the shipped pair.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :presets +presets-schema+
         :default-preset (schemastery:schema-string)))
  "The plugin's configuration shape: the preset table and the new-session default.

`:DEFAULT-PRESET' has no schema default on purpose: when it is absent the
constructor infers one from the composed sandbox and approval defaults, and an
absent member is dropped so the two cases stay distinct.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

Construction calls this before any slot is written, so a refused table leaves no
half-mounted service behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    validated))

;;; ---------------------------------------------------------------------------
;;; The `permissions' projection unit
;;; ---------------------------------------------------------------------------

(defparameter +permission-state-schema+
  (schemastery:schema-object
   (list :preset (schemastery:schema-required
                  (schemastery:schema-union
                   (list (schemastery:schema-string)
                         (schemastery:schema-const nil))))
         :sandbox (schemastery:schema-required
                   (schemastery:schema-union
                    (append (mapcar #'schemastery:schema-const +sandbox-modes+)
                            (list (schemastery:schema-const nil)))))
         :approval (schemastery:schema-required
                    (schemastery:schema-union
                     (append (mapcar #'schemastery:schema-const +approval-policies+)
                             (list (schemastery:schema-const nil)))))
         :seeded (schemastery:schema-required (schemastery:schema-boolean))))
  "The projection unit's state shape: the last seen value of each knob, NIL before
an override, plus whether the log contains a constructor-seed boundary.

All four members are required, as the original's `.strict()' object is: a state
built by this unit always states every knob.")

(alexandria:define-constant +empty-knobs+ (list :preset nil :sandbox nil :approval nil)
  :test #'equalp
  :documentation "The knob state for the empty log: every knob at its composition default.")

(defparameter +permission-selection-schema+
  (schemastery:schema-object
   (list :current-value (schemastery:schema-required
                         (schemastery:schema-min (schemastery:schema-string) 1))))
  "The `permissions' projection's served shape: the effective current value only.

The selectable options come from the process-level catalog, never from session
history, which is why this is one non-empty string and nothing else.")

(defun %apply-permission-event (state event)
  "The unit's transition for one committed EVENT.

An unrelated event answers the SAME state reference, which is what produces no
downstream work; a knob event replaces exactly one member and keeps the rest."
  (let ((type (event-type event))
        (data (event-data event)))
    (case type
      (:permission/preset (%state-with state :preset (getf data :preset)))
      (:sandbox/mode (%state-with state :sandbox (getf data :mode)))
      (:approval/policy (%state-with state :approval (getf data :policy)))
      (:session/end-seed (%state-with state :seeded t))
      (t state))))

(defun %state-with (state key value)
  "STATE with exactly KEY replaced by VALUE, the original's spread."
  (list :preset (if (eq key :preset) value (getf state :preset))
        :sandbox (if (eq key :sandbox) value (getf state :sandbox))
        :approval (if (eq key :approval) value (getf state :approval))
        :seeded (if (eq key :seeded) value (getf state :seeded))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service permission-preset-service
    (:documentation
     "Owns the deployment's configured permission presets, the fixed Auto
integration hook, and their one write path.

SHELL and APPROVAL are the two services whose current values this module folds a
preset from; SESSIONS is the store whose already-existing sessions are pinned at
activation; PROJECTIONS is the mandatory projection registry the `permissions'
unit registers with.  SETTINGS is the optional settings provider the new-session
default section is installed on, and COMMANDS the optional command registry the
`/permission' command registers with.  CONTEXT is the registration context that
owns the listener, the section, and the command; CONFIGURATION is the row's own
config plist.

No body resolves a service through `cordis:context-get'.  ACTIVATE keeps every
disposer and DEACTIVATE runs them in reverse.  The four retained slots
(PRESETS, AUTO-ADMIT, DEFAULT-SETTINGS, PROJECTION-HANDLE) are internal readers
the protocol below uses; no consumer reads them directly.")
  ((context :initarg :context
            :reader permission-preset-service-context)
   (shell :initarg :shell
          :reader permission-preset-service-shell)
   (approval :initarg :approval
             :reader permission-preset-service-approval)
   (sessions :initarg :sessions
             :reader permission-preset-service-sessions)
   (projections :initarg :projections
                :reader permission-preset-service-projections)
   (settings :initarg :settings :initform nil
             :reader permission-preset-service-settings)
   (commands :initarg :commands :initform nil
             :reader permission-preset-service-commands)
   (configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor permission-preset-service-configuration)
   (default-entry :initform nil
                  :accessor permission-preset-service-default-entry)
   (disposers :initform '()
              :accessor permission-preset-service-disposers)
   ;; The four retained slots the protocol reads.  They are internal: consumers
   ;; read presets through PERMISSION-PRESET-SERVICE-NAMES/RESOLVE, the Auto gate
   ;; through REGISTER-AUTO, and the default through
   ;; PERMISSION-PRESET-SERVICE-DEFAULT-PRESET.
   (presets :initform '()
            :accessor permission-preset-service-presets)
   (auto-admit :initform nil
               :accessor permission-preset-service-auto-admit)
   (default-settings :initform nil
                     :accessor permission-preset-service-default-settings)
   (projection-handle :initform nil
                      :accessor permission-preset-service-projection-handle)))

(defun %service-requirement (service)
  "Refuse a construction that omits one of the service's mandatory dependencies."
  (dolist (entry (list (cons :context (permission-preset-service-context service))
                       (cons :shell (permission-preset-service-shell service))
                       (cons :approval (permission-preset-service-approval service))
                       (cons :sessions (permission-preset-service-sessions service))))
    (unless (cdr entry)
      (error "permission-preset-service requires ~a as a constructor argument"
             (car entry))))
  service)

;;; ---------------------------------------------------------------------------
;;; The knobs this module reads
;;; ---------------------------------------------------------------------------

(defun %shell-mode (service)
  "The sandbox mode the mounted shell executor confines with, or NIL.

The capability fact a preset bundles, so an executor that confines nothing makes
this plugin a misconfiguration rather than a control that changes nothing."
  (shell-sandbox-mode (permission-preset-service-shell service)))

(defun %approval-policy (service)
  "The approval service's configured default policy, or `:ASK'.

Read through CORDIS:SERVICE-CONFIG, which the native approval service answers.
The `:ASK' fallback covers a plainer plist stand-in (whose `:CONFIG' member holds
the policy) and a provider whose config states none."
  (let ((approval (permission-preset-service-approval service)))
    (or (handler-case (getf (cordis:service-config approval) :policy)
          (error () nil))
        (and (consp approval) (getf (getf approval :config) :policy))
        :ask)))

;;; ---------------------------------------------------------------------------
;;; The preset table
;;; ---------------------------------------------------------------------------

(defun %spec-of (service name)
  "The spec NAME resolves to, or NIL when NAME is neither configured nor live Auto."
  (let ((found (or (cdr (assoc name
                               (permission-preset-service-presets
                                service)
                               :test #'equal))
                   (and (equal name +auto-preset+)
                        (permission-preset-service-auto-admit
                         service)
                        +auto-preset-spec+))))
    (and found (ensure-preset-spec found))))

(defun %matches-p (spec sandbox approval)
  "Whether SPEC bundles exactly SANDBOX and APPROVAL."
  (and (eq (preset-spec-sandbox spec) sandbox)
       (eq (preset-spec-approval spec) approval)))

(defun %derive (service state)
  "Resolve the preset matching STATE's effective knob values.

A still-matching last selection wins shared-bundle ties; otherwise the first
configured match wins.  Answers `custom' when no available preset matches — a
state, never an error."
  (let* ((sandbox (or (getf state :sandbox) (%shell-mode service)))
         (approval (or (getf state :approval) (%approval-policy service)))
         (preset (getf state :preset)))
    (when preset
      (let ((spec (%spec-of service preset)))
        (when (and spec (%matches-p spec sandbox approval))
          (return-from %derive preset))))
    (dolist (entry (permission-preset-service-presets
                    service)
             +custom-preset+)
      (when (%matches-p (cdr entry) sandbox approval)
        (return-from %derive (car entry))))))

(defgeneric permission-preset-service-names (service)
  (:documentation
   "Every switchable preset name: configured entries in declaration order, then
Auto while its integration is live."))

(defmethod permission-preset-service-names ((service permission-preset-service))
  (append (mapcar #'car
                  (permission-preset-service-presets
                   service))
          (when (permission-preset-service-auto-admit
                 service)
            (list +auto-preset+))))

(defgeneric permission-preset-service-resolve (service name)
  (:documentation
   "NAME's configured bundle, or the live Auto bundle.

Signals UNKNOWN-PRESET-ERROR when NAME is neither configured nor the currently
live Auto preset."))

(defmethod permission-preset-service-resolve ((service permission-preset-service) name)
  (let ((spec (%spec-of service name)))
    (unless spec
      (error 'unknown-preset-error :name name
                                   :known (permission-preset-service-names service)))
    spec))

(defgeneric permission-preset-service-option-of (service name)
  (:documentation
   "The client option for NAME, or for the derived `custom'.

A missing label falls back to the preset key, and an unstated description is
omitted rather than carried as a null."))

(defmethod permission-preset-service-option-of ((service permission-preset-service) name)
  (if (equal name +custom-preset+)
      (list :value +custom-preset+ :name "Custom"
            :description "Current sandbox and approval settings do not match a preset.")
      (let ((spec (permission-preset-service-resolve service name)))
        (list* :value name
               :name (or (preset-spec-name spec) name)
               (when (preset-spec-description spec)
                 (list :description (preset-spec-description spec)))))))

(defgeneric permission-preset-service-catalog (service)
  (:documentation
   "The process-level catalog exposed to current-session UI.

Answers `(:OPTIONS VECTOR)' holding every currently selectable preset in
contribution order — the port of the original's `@Remote('catalog')' method."))

(defmethod permission-preset-service-catalog ((service permission-preset-service))
  (list :options
        (map 'vector (lambda (name) (permission-preset-service-option-of service name))
             (permission-preset-service-names service))))

;;; ---------------------------------------------------------------------------
;;; The session reads
;;; ---------------------------------------------------------------------------

(defun %permission-state (service session)
  "SESSION's folded permission state.

Signals PERMISSION-PROJECTION-MISSING-ERROR when the `permissions' key is not
registered, which is the original's `undefined' answer turned into the failure
its `current' makes of it."
  (let ((handle
          (permission-preset-service-projection-handle
           service)))
    (unless handle
      (error 'permission-projection-missing-error))
    (projection-handle-state-of handle session)))

(defgeneric permission-preset-service-current (service session)
  (:documentation
   "The preset SESSION's effective knob values resolve to, or `custom'."))

(defmethod permission-preset-service-current ((service permission-preset-service) session)
  (%derive service (%permission-state service session)))

(defgeneric permission-preset-service-default-preset (service)
  (:documentation
   "The preset currently selected as the default for future sessions."))

(defmethod permission-preset-service-default-preset ((service permission-preset-service))
  (getf (funcall
         (permission-preset-service-default-settings
          service))
        :default-preset))

;;; ---------------------------------------------------------------------------
;;; The write path
;;; ---------------------------------------------------------------------------

(defun %apply-permission (service session name set-approval)
  "Apply one preset through its durable identity and canonical knob setters.

SET-APPROVAL is called with the policy to write when the approval knob moves: the
command path queues a live transition, while SET appends directly.  Selecting the
effective preset again changes no knob and appends nothing."
  (let ((spec (permission-preset-service-resolve service name)))
    (when (equal name +auto-preset+)
      (let ((admit
              (permission-preset-service-auto-admit
               service)))
        (when admit (funcall admit))))
    (let ((current (permission-preset-service-current service session))
          (state (%permission-state service session)))
      (unless (equal current name)
        (session-append session :permission/preset (list :preset name)))
      (unless (eq (preset-spec-sandbox spec) (or (getf state :sandbox) (%shell-mode service)))
        (set-sandbox-mode session (preset-spec-sandbox spec)))
      (unless (eq (preset-spec-approval spec)
                  (or (getf state :approval) (%approval-policy service)))
        (funcall set-approval (preset-spec-approval spec))))
    nil))

(defgeneric permission-preset-service-set (service session name)
  (:documentation
   "Record a changed preset, then update each changed knob through its own setter.

Unknown names signal; selecting the effective preset again appends nothing."))

(defmethod permission-preset-service-set ((service permission-preset-service) session name)
  (%apply-permission service session name
                     (lambda (policy) (set-approval-policy session policy))))

(defgeneric permission-preset-service-register-auto (service ctx admit)
  (:documentation
   "Publish the fixed current-session Auto preset for CTX's effect lifetime.

ADMIT is the synchronous gate run before any live Auto selection or restore.  CTX
is the registering integration's context — the original reaches it through the
traceable proxy `this.ctx`, so the registration belongs to the caller's fiber and
unloading that integration removes Auto; the returned disposer removes it early.
A second registration signals."))

(defmethod permission-preset-service-register-auto
    ((service permission-preset-service) ctx admit)
  (cordis:context-effect
   ctx
   (lambda ()
     (when (permission-preset-service-auto-admit
            service)
       (error 'auto-preset-already-registered-error))
     (setf (permission-preset-service-auto-admit
            service)
           admit)
     (%emit-catalog-changed service)
     (lambda ()
       (setf (permission-preset-service-auto-admit
              service)
             nil)
       (%emit-catalog-changed service)
       nil))
   "permissionPresets.registerAuto()"))

;;; ---------------------------------------------------------------------------
;;; The catalog notification
;;; ---------------------------------------------------------------------------

(defun %emit-catalog-changed (service)
  "Publish a payload-free catalog invalidation, containing listener failures.

Every listener runs even when an earlier one fails, and each failure is logged as
one warning; see the file header for why the dispatch mode is `:PARALLEL'."
  (let ((ctx (permission-preset-service-context service)))
    (handler-case
        (cordis:context-parallel ctx +catalog-changed-event+)
      (cordis:aggregate-error (condition)
        (dolist (failure (cordis:aggregate-error-errors condition))
          (cordis:logger-warn
           (cordis:context-logger ctx)
           "permission: catalog-changed listener failed: ~a"
           (princ-to-string failure)))))
    nil))

;;; ---------------------------------------------------------------------------
;;; The new-session default
;;; ---------------------------------------------------------------------------

(defun %pin-initial-permission (service session)
  "Fill every missing permission fact before SESSION is published.

A genuinely fresh session uses the current user default; a seeded or partially
initialized session keeps its effective knob values and only gains the missing
durable facts.  A stored Auto identity requires its live integration and passes its
admission check before publication."
  (let* ((state (%permission-state service session))
         (preset (getf state :preset))
         (sandbox (getf state :sandbox))
         (approval (getf state :approval))
         (seeded (getf state :seeded)))
    (when (equal preset +auto-preset+)
      (let ((admit
              (permission-preset-service-auto-admit
               service)))
        (unless admit
          (error 'auto-preset-without-integration-error))
        (funcall admit)))
    (if (and (null preset) (null sandbox) (null approval) (not seeded))
        (let* ((name (permission-preset-service-default-preset service))
               (spec (permission-preset-service-resolve service name)))
          (session-append session :permission/preset (list :preset name))
          (set-sandbox-mode session (preset-spec-sandbox spec))
          (set-approval-policy session (preset-spec-approval spec)))
        (let ((effective (%derive service state)))
          (when (and (null preset) (not (equal effective +custom-preset+)))
            (session-append session :permission/preset (list :preset effective)))
          (when (null sandbox)
            (set-sandbox-mode session (%shell-mode service)))
          (when (null approval)
            (set-approval-policy session (%approval-policy service)))))
    nil))

;;; ---------------------------------------------------------------------------
;;; The optional children
;;; ---------------------------------------------------------------------------

(defun %settings-schema (service)
  "The settings schema for the new-session default: the configured names, each
choice carrying its preset's display label when it has one."
  (schemastery:schema-object
   (list :default-preset
         (schemastery:schema-required
          (schemastery:schema-union
           (mapcar (lambda (entry)
                     (let ((choice (schemastery:schema-const (car entry)))
                           (label (getf (cdr entry) :name)))
                       (if label
                           (schemastery:schema-description choice label)
                           choice)))
                   (permission-preset-service-presets
                    service)))))))

(defun %install-settings (service ctx base)
  "Join the settings surface as an optional child of CTX, answering its fiber.

The provider instance is the constructor argument; the injection exists only to
own the section's effects, so disposing the answered fiber withdraws them and
restores the composition entry."
  (cordis:context-inject
   ctx (list 'settings)
   (lambda (settings-ctx config)
     (declare (ignore config))
     (settings-install-section
      (permission-preset-service-settings service)
      settings-ctx
      +permission-settings-namespace+
      (%settings-schema service)
      base
      (list :set-source
            (lambda (current)
              (setf (permission-preset-service-default-settings
                     service)
                    current))
            :on-change (lambda () nil))
      :owner ctx))))

(defun %permission-command (service invocation)
  "Handle one `/permission' submission, answering a CommandResult plist.

A bare invocation reports the current preset and the table; an unknown name is an
error carrying the same no-self-labelling text rule as the success path."
  (let* ((raw (getf invocation :raw-input))
         (name (string-trim +whitespace+ raw))
         (names (permission-preset-service-names service)))
    (cond
      ((zerop (length name))
       (list :kind :success
             :text (format nil "current preset ~a (available: ~{~a~^, ~})"
                           (permission-preset-service-current
                            service (agent-session (getf invocation :agent)))
                           names)))
      ((not (member name names :test #'equal))
       (list :kind :error
             :text (format nil "unknown preset \"~a\" (available: ~{~a~^, ~})"
                           name names)))
      (t
       (%apply-permission
        service (agent-session (getf invocation :agent)) name
        (lambda (policy)
          (approval-service-set-policy (permission-preset-service-approval service)
                                       (getf invocation :agent) policy)))
       (list :kind :success :text (format nil "preset ~a" name))))))

(defun %install-command (service ctx)
  "Register the `/permission' command as an optional child of CTX, answering its fiber.

The registry instance is the constructor argument; the injection owns the
registration's effect, so disposing the answered fiber unregisters the command."
  (cordis:context-inject
   ctx (list +commands-service-name+)
   (lambda (command-ctx config)
     (declare (ignore config))
     (command-runtime-register
      (permission-preset-service-commands service)
      command-ctx
      (list "definitionId" (command-definition-id "@deepseek-ai/dsh-permission-presets")
            "name" "permission"
            "description" "Switch the permission preset (sandbox mode + approval policy)"
            "input" (list "hint" "<preset>")
            "handler" (lambda (invocation) (%permission-command service invocation)))))))

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defmethod initialize-instance :after ((service permission-preset-service)
                                       &key &allow-other-keys)
  "Read the configured table, refuse the reserved names, and resolve the default.

The reserved names, the unconfined executor, and an unmatched default are refused
before ACTIVATE registers anything, so a misconfigured deployment fails without
leaving a half-mounted service."
  (%service-requirement service)
  (let* ((config (%resolve-configuration
                  (permission-preset-service-configuration service)))
         (table (getf config :presets))
         (names (loop for (name nil) on table by #'cddr collect name)))
    (when (member +custom-preset+ names :test #'equal)
      (error 'custom-preset-name-reserved-error))
    (when (member +auto-preset+ names :test #'equal)
      (error 'auto-preset-name-reserved-error))
    (unless (%shell-mode service)
      (error 'unconfined-executor-error))
    (setf (permission-preset-service-configuration service) config
          ;; The configuration is a plist, because that is what SCHEMASTERY
          ;; validated; the table is an ordered alist, because that is what the
          ;; readers walk.
          (permission-preset-service-presets
           service)
          (loop for (name spec) on table by #'cddr collect (cons name spec)))
    (let* ((inferred (%derive service +empty-knobs+))
           (default (or (getf config :default-preset) inferred)))
      (when (equal default +custom-preset+)
        (error 'default-preset-unmatched-error))
      (permission-preset-service-resolve service default)
      (let ((base (list :default-preset default)))
        (setf (permission-preset-service-default-entry service) base
              (permission-preset-service-default-settings
               service)
              (lambda () base)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The lifecycle
;;; ---------------------------------------------------------------------------

(defun %make-permission-projection (service)
  "The `permissions' projection unit this service registers."
  (make-projection-definition
   :key +permissions-projection-key+
   :state-version +permissions-state-version+
   :state-schema +permission-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (append +empty-knobs+ (list :seeded nil)))
   :apply #'%apply-permission-event
   :wire-view-schema +permission-selection-schema+
   :wire-view (lambda (state) (list :current-value (%derive service state)))))

(defmethod activate ((service permission-preset-service))
  "Register the projection, the listeners, the settings section, and the command.

Every registration's disposer is kept the moment it lands, so a later failure is
withdrawn through DEACTIVATE and the context's rollback never leaves a handler
naming a dead service.  The projection registry is mandatory, as it was for the
source's injection; the settings provider and the command registry are optional."
  (let ((projections (permission-preset-service-projections service))
        (sessions (permission-preset-service-sessions service))
        (ctx (permission-preset-service-context service))
        (disposers '()))
    (unless projections
      (error "permission-preset-service requires a :PROJECTIONS registry instance"))
    (unless sessions
      (error "permission-preset-service requires a :SESSIONS instance"))
    (unless ctx
      (error "permission-preset-service requires a :CONTEXT instance"))
    (setf (permission-preset-service-disposers service) '()
          (permission-preset-service-projection-handle
           service)
          nil)
    (labels ((keep (dispose)
               (setf disposers (append disposers (list dispose))
                     (permission-preset-service-disposers service) disposers)))
      (handler-case
          (progn
            (when (permission-preset-service-settings service)
              (let ((fiber (%install-settings
                            service ctx
                            (permission-preset-service-default-entry service))))
                (keep (lambda () (cordis:fiber-dispose fiber)))))
            (let ((handle
                    (session-projection-registry-register
                     projections ctx (%make-permission-projection service))))
              (setf (permission-preset-service-projection-handle
                     service)
                    handle)
              (keep (lambda () (projection-handle-dispose handle))))
            ;; 0.2.1-rc.3 pins the defaults when the AGENT is created: a creation
            ;; listener cannot write the session, and the defaults are an agent
            ;; fact.
            (keep (cordis:context-on
                   ctx 'agent/created
                   (lambda (payload)
                     (%pin-initial-permission service
                                              (agent-session (getf payload :agent))))))
            (when (permission-preset-service-commands service)
              (let ((fiber (%install-command service ctx)))
                (keep (lambda () (cordis:fiber-dispose fiber)))))
            (dolist (session (session-store-list sessions))
              (%pin-initial-permission service session))
            service)
        (error (condition)
          (deactivate service)
          (error condition))))))

(defmethod deactivate ((service permission-preset-service))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released handle is already disposed.  The
composition entry becomes the default source again once the section is gone."
  (dolist (dispose (reverse (permission-preset-service-disposers service)))
    (funcall dispose))
  (setf (permission-preset-service-disposers service) '()
        (permission-preset-service-projection-handle
         service)
        nil)
  (let ((entry (permission-preset-service-default-entry service)))
    (when entry
      (setf (permission-preset-service-default-settings
             service)
            (lambda () entry))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The framework accessor this class answers
;;; ---------------------------------------------------------------------------
;;; The optional children and the catalog event are owned by the registration
;;; context.  A native instance is not a framework service, so the accessor
;;; answers the constructor argument instead of a framework slot.

(defmethod cordis:service-ctx ((service permission-preset-service))
  "The registration context the optional children and the catalog event use.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (permission-preset-service-context service))
