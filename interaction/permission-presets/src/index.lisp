;;;; index.lisp --- user-facing permission presets over two independent knobs
;;;;
;;;; Port of `packages/interaction/permission-presets/src/index.ts'.  A switch
;;;; records the selected preset as durable, log-only user intent, then writes the
;;;; CHANGED knobs through their canonical setters.  Execution, prompt narration,
;;;; and replay keep reading their own knob folds, so this module owns no
;;;; behaviour of its own beyond the fold that turns those knobs into a preset
;;;; name.  The preset event preserves user intent when two presets share a
;;;; bundle.
;;;;
;;;; The read side is a process-level catalog plus the `permissions` session
;;;; projection, whose served value is only the effective current value; the write
;;;; side is the `/permission` command.  An Auto review integration may publish one
;;;; fixed, current-session-only preset behind a synchronous admission check, while
;;;; the configured settings default stays limited to the configured table.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service is a DEFSERVICE, and the Typert Remote face is dropped
;;;;     `class PermissionPresetService extends TypertRemoteService' with
;;;;     `@Remote('catalog')' is a plain CORDIS:DEFSERVICE.  This repository does
;;;;     not port typert's protocol, so `catalog' is the ordinary method
;;;;     PERMISSION-PRESET-SERVICE-CATALOG — the same reduction
;;;;     EIKONAL.HARNESS.FEEDBACK.COMMAND-FEEDBACK and EIKONAL.HARNESS.SUBAGENT.SUBAGENT already made.
;;;;
;;;;   A preset bundle is a plist, and a table is an ordered alist
;;;;     `Record<string, PresetSpec>' becomes a plist keyed by the preset name
;;;;     STRING, because the name is what the durable `permission/preset' payload
;;;;     and the command text carry verbatim.  `Object.keys' insertion order is
;;;;     the plist's own order, so the table's declaration order is preserved
;;;;     without a parallel key list.
;;;;
;;;;   The two knob reads take the service value's shape into account
;;;;     `ctx.shell.sandboxMode' is SHELL-SANDBOX-MODE, the generic every executor
;;;;     answers.  `ctx.approval.config.policy' is the approval service's
;;;;     configured policy, defaulting to `:ASK' exactly as the original's `??'
;;;;     does — which is also what lets a test mount a plainer approval stand-in.
;;;;
;;;;   There is no asynchrony
;;;;     Every `await' is the value, a `void' return is NIL, and the async
;;;;     `catalog-changed' rejection handling has no counterpart: a Common Lisp
;;;;     listener either returns or signals.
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
;;;;     The original's eight plain `Error's are classes in ERRORS.LISP.

(in-package #:eikonal.harness.interaction.permission-presets)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +permission-presets-service-name+ 'permission-presets
  "The name the service registers under, as a context key.

Upstream spells the binding `permissionPresets'; a service is resolved by the key
it was provided under, and EQUAL keeps a symbol and a string apart, so the name is
one exported symbol rather than one string each caller spells.")

(alexandria:define-constant +permission-presets-inject+ (list +shell-service-name+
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

(alexandria:define-constant +auto-preset-spec+ (list :sandbox :danger-full-access :approval :never)
  :test #'equalp
  :documentation "The fixed execution bundle the live Auto integration publishes.")

(alexandria:define-constant +permission-settings-namespace+ "permission"
  :test #'equalp
  :documentation "The settings namespace carrying the default for future sessions.")

(alexandria:define-constant +permissions-projection-key+ "permissions"
  :test #'equalp
  :documentation "The session-projection key the permission overrides fold into.

A string, because it is the key this unit's served value and its checkpoint row
carry on the wire and in the durable projection cache.")

(alexandria:define-constant +permissions-state-version+ 2
  :test #'equalp
  :documentation "The persisted-cache invalidation version of the `permissions' unit.")

(defconstant +catalog-changed-event+ 'permission-presets/catalog-changed
  "The payload-free event a client subscribes to before re-reading the catalog.

A constant rather than a spelling each side writes, because a Common Lisp event
name is one symbol: two packages spelling it intern two different symbols.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters the command trims off its raw input.")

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
;;; Configuration
;;; ---------------------------------------------------------------------------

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

(alexandria:define-constant +default-presets+ (list "workspace-write"
        (list :sandbox :workspace-write :approval :ask :name "workspace-write"
              :description "Write inside the workspace and permitted temporary directories; wider retries require approval.")
        "danger-full-access"
        (list :sandbox :danger-full-access :approval :never :name "danger-full-access"
              :description "Full file access without approval prompts."))
  :test #'equalp
  :documentation "The shipped preset table: `workspace-write' (`workspace-write' + `ask') and
`danger-full-access' (`danger-full-access' + `never').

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

(cordis:defservice permission-preset-service (cordis:service)
    ((presets :initform '() :accessor permission-preset-service-presets)
     (auto-admit :initform nil :accessor permission-preset-service-auto-admit)
     (default-settings :initform nil :accessor permission-preset-service-default-settings)
     ;; 0.2.1-rc.3: the registration hands back a retained reader; the service keeps
     ;; it instead of asking the registry for a key another plugin may own.
     (projection-handle :initform nil :accessor permission-preset-service-projection-handle))
  :provide +permission-presets-service-name+
  :config #'validate-config
  :inject +permission-presets-inject+
  :documentation
  "Owns the deployment's configured permission presets, the fixed Auto integration
hook, and their one write path, registered as the `permissionPresets' service.

Requires a confining shell executor and the approval service; unmatched knob values
are reported as `custom' rather than as an error.  The projection registry is a
mandatory injection, because the `permissions' unit is registered at construction;
the settings provider and the command registry are optional children.")

;;; ---------------------------------------------------------------------------
;;; The knobs this module reads
;;; ---------------------------------------------------------------------------

(defun %ctx-service (service name)
  "The service NAME as SERVICE's own context sees it."
  (cordis:context-get (cordis:service-ctx service) name))

(defun %shell-mode (service)
  "The sandbox mode the mounted shell executor confines with, or NIL.

The capability fact a preset bundles, so an executor that confines nothing makes
this plugin a misconfiguration rather than a control that changes nothing."
  (shell-sandbox-mode (%ctx-service service +shell-service-name+)))

(defun %approval-policy (service)
  "The approval service's configured default policy, or `:ASK'.

Read from the service's resolved config, which the schema has already defaulted;
the `:ASK' fallback covers a plainer stand-in mounted in place of the service."
  (let ((approval (%ctx-service service +approval-service-name+)))
    (or (if (typep approval 'cordis:service)
            (getf (cordis:service-config approval) :policy)
            (getf (getf approval :config) :policy))
        :ask)))

(defun %projection-registry (service)
  "The projection registry SERVICE registered its unit into."
  (%ctx-service service +session-projections-service-name+))

;;; ---------------------------------------------------------------------------
;;; The preset table
;;; ---------------------------------------------------------------------------

(defun %spec-of (service name)
  "The spec NAME resolves to, or NIL when NAME is neither configured nor live Auto."
  (let ((found (or (cdr (assoc name (permission-preset-service-presets service) :test #'equal))
                   (and (equal name +auto-preset+)
                        (permission-preset-service-auto-admit service)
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
    (dolist (entry (permission-preset-service-presets service) +custom-preset+)
      (when (%matches-p (cdr entry) sandbox approval)
        (return-from %derive (car entry))))))

(defun permission-preset-service-names (service)
  "Every switchable preset name: configured entries in declaration order, then Auto
while its integration is live."
  (append (mapcar #'car (permission-preset-service-presets service))
          (when (permission-preset-service-auto-admit service)
            (list +auto-preset+))))

(defun permission-preset-service-resolve (service name)
  "NAME's configured bundle, or the live Auto bundle.

Signals UNKNOWN-PRESET-ERROR when NAME is neither configured nor the currently
live Auto preset."
  (let ((spec (%spec-of service name)))
    (unless spec
      (error 'unknown-preset-error :name name
                                   :known (permission-preset-service-names service)))
    spec))

(defun permission-preset-service-option-of (service name)
  "The client option for NAME, or for the derived `custom'.

A missing label falls back to the preset key, and an unstated description is
omitted rather than carried as a null."
  (if (equal name +custom-preset+)
      (list :value +custom-preset+ :name "Custom"
            :description "Current sandbox and approval settings do not match a preset.")
      (let ((spec (permission-preset-service-resolve service name)))
        (list* :value name
               :name (or (preset-spec-name spec) name)
               (when (preset-spec-description spec)
                 (list :description (preset-spec-description spec)))))))

(defun permission-preset-service-catalog (service)
  "The process-level catalog exposed to current-session UI.

Answers `(:OPTIONS VECTOR)' holding every currently selectable preset in
contribution order — the port of the original's `@Remote('catalog')' method."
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
  (let ((handle (permission-preset-service-projection-handle service)))
    (unless handle
      (error 'permission-projection-missing-error))
    (projection-handle-state-of handle session)))

(defun permission-preset-service-current (service session)
  "The preset SESSION's effective knob values resolve to, or `custom'."
  (%derive service (%permission-state service session)))

(defun permission-preset-service-default-preset (service)
  "The preset currently selected as the default for future sessions."
  (getf (funcall (permission-preset-service-default-settings service))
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
      (let ((admit (permission-preset-service-auto-admit service)))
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

(defun permission-preset-service-set (service session name)
  "Record a changed preset, then update each changed knob through its own setter.

Unknown names signal; selecting the effective preset again appends nothing."
  (%apply-permission service session name
                     (lambda (policy) (set-approval-policy session policy))))

(defun permission-preset-service-register-auto (service ctx admit)
  "Publish the fixed current-session Auto preset for CTX's effect lifetime.

ADMIT is the synchronous gate run before any live Auto selection or restore.  CTX
is the registering integration's context — the original reaches it through the
traceable proxy `this.ctx`, so the registration belongs to the caller's fiber and
unloading that integration removes Auto; the returned disposer removes it early.
A second registration signals."
  (cordis:context-effect
   ctx
   (lambda ()
     (when (permission-preset-service-auto-admit service)
       (error 'auto-preset-already-registered-error))
     (setf (permission-preset-service-auto-admit service) admit)
     (%emit-catalog-changed service)
     (lambda ()
       (setf (permission-preset-service-auto-admit service) nil)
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
  (let ((ctx (cordis:service-ctx service)))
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
      (let ((admit (permission-preset-service-auto-admit service)))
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
                   (permission-preset-service-presets service)))))))

(defun %install-settings (service ctx base)
  "Join the settings surface as an optional child of CTX."
  (cordis:context-inject
   ctx (list 'settings)
   (lambda (settings-ctx config)
     (declare (ignore config))
     (settings-install-section
      (cordis:context-get settings-ctx 'settings) ctx
      +permission-settings-namespace+
      (%settings-schema service)
      base
      (list :set-source
            (lambda (current)
              (setf (permission-preset-service-default-settings service) current))
            :on-change (lambda () nil))))))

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
          (approval-service-set-policy (%ctx-service service +approval-service-name+)
                                       (getf invocation :agent) policy)))
       (list :kind :success :text (format nil "preset ~a" name))))))

(defun %install-command (service ctx)
  "Register the `/permission' command as an optional child of CTX."
  (cordis:context-inject
   ctx (list +commands-service-name+)
   (lambda (command-ctx config)
     (declare (ignore config))
     (command-runtime-register
      (cordis:context-get command-ctx +commands-service-name+)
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
  "Read the configured table, register the projection unit, and mount the children.

The reserved names and the unconfined executor are refused before anything is
registered, so a misconfigured fiber fails without leaving a half-mounted
service."
  (let* ((ctx (cordis:service-ctx service))
         (config (cordis:service-config service))
         (table (getf config :presets))
         (names (loop for (name nil) on table by #'cddr collect name)))
    (when (member +custom-preset+ names :test #'equal)
      (error 'custom-preset-name-reserved-error))
    (when (member +auto-preset+ names :test #'equal)
      (error 'auto-preset-name-reserved-error))
    (unless (%shell-mode service)
      (error 'unconfined-executor-error))
    ;; The configuration is a plist, because that is what SCHEMASTERY validated;
    ;; the table is an ordered alist, because that is what the readers walk.
    (setf (permission-preset-service-presets service)
          (loop for (name spec) on table by #'cddr collect (cons name spec)))
    (let* ((inferred (%derive service +empty-knobs+))
           (default (or (getf config :default-preset) inferred)))
      (when (equal default +custom-preset+)
        (error 'default-preset-unmatched-error))
      (permission-preset-service-resolve service default)
      (let ((base (list :default-preset default)))
        (setf (permission-preset-service-default-settings service) (lambda () base))
        (%install-settings service ctx base)))
    (setf (permission-preset-service-projection-handle service)
          (session-projection-registry-register
           (%projection-registry service) ctx
     (make-projection-definition
      :key +permissions-projection-key+
      :state-version +permissions-state-version+
      :state-schema +permission-state-schema+
      :init (lambda (header inherited)
              (declare (ignore header inherited))
              (append +empty-knobs+ (list :seeded nil)))
      :apply #'%apply-permission-event
           :wire-view-schema +permission-selection-schema+
           :wire-view (lambda (state) (list :current-value (%derive service state))))))
    ;; 0.2.1-rc.3 pins the defaults when the AGENT is created: a creation listener
    ;; cannot write the session, and the defaults are an agent fact.
    (cordis:context-on ctx 'agent/created
                       (lambda (payload)
                         (%pin-initial-permission service
                                                  (agent-session (getf payload :agent)))))
    (dolist (session (session-store-list (%ctx-service service +sessions-service-name+)))
      (%pin-initial-permission service session))
    (%install-command service ctx))
  nil)
