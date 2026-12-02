;;;; index.lisp --- the default model selection service
;;;;
;;;; Port of @deepseek-ai/dsh-agent-default-model (src/index.ts).
;;;;
;;;; The default model selection for an Agent created without one.  It owns the
;;;; selection independently of any Host or transport: a composition entry that
;;;; stays usable with no settings provider, and a user layer read live the
;;;; moment one is mounted.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with its `:config' validator, its `:provide' key,
;;;;     and the `cordis:context-get' in its operations becomes
;;;;     AGENT-DEFAULT-MODEL-SERVICE: the registration context, the optional
;;;;     settings provider, and the row's composition entry are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE validates the entry, seeds the fallback source, installs the
;;;;     settings section when a provider was supplied, and keeps every
;;;;     disposer; DEACTIVATE runs them in reverse and re-seeds the entry.
;;;;
;;;;   The settings provider is a constructor argument
;;;;     `ctx.get(\"settings\")' inside the injection callback read the reflection
;;;;     store.  The native composition supplies the settings instance before it
;;;;     constructs this service, so the callback installs the section on that
;;;;     instance directly.  Only the fallback's lifetime still needs the
;;;;     injection fiber: the section is installed with the consumer as OWNER so
;;;;     losing the provider re-seeds the composition entry.
;;;;
;;;;   `ReasoningEffortId' is the string itself
;;;;     The original brands the effort with a phantom type.  A brand has no
;;;;     run-time counterpart, so the selection carries the effort string the
;;;;     store already holds.
;;;;
;;;;   A selection is a plist built by the agent package
;;;;     `currentSelection()' answers an object literal upstream; here it is the
;;;;     plist EIKONAL.HARNESS.CORE.AGENT's constructor builds, which is the same
;;;;     shape the logged request header carries and the loop compares against.
;;;;
;;;;   An absent provider is a NIL constructor argument
;;;;     `this.ctx.get('settings')?.replace(…)' reads the reflection store, which
;;;;     answers NIL when nothing provides the service.  Here the settings slot
;;;;     holds the instance the composition supplied, NIL when it supplied none,
;;;;     and a provider that has detached is recognised by its stopped flag; the
;;;;     write is skipped either way rather than failing.
;;;;
;;;;   The service name is hyphenated
;;;;     `agentDefaultModel' is spelled `agent-default-model', as this port spells
;;;;     every camelCase service name.

(in-package #:eikonal.harness.native.agent-default-model)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-model-service-name+ 'agent-default-model
  :test #'eq
  :documentation "The name this service registers under, as a context key.

See EIKONAL.HARNESS.CORE.TOOLS's +TOOL-RUNTIME-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context matches a service by the caller's own
symbol, so the name is one exported symbol every consumer imports.")

(alexandria:define-constant +settings-ns+ "agent-default-model"
  :test #'equalp
  :documentation "The settings namespace this service's section is stored under.

The service's own name, which is also the section key a user's settings document
shows.  A constant with an EQUALP test, so reloading a fasl that states the same
value is accepted rather than refused as a changed DEFCONSTANT.")

;;; ---------------------------------------------------------------------------
;;; Schemas
;;; ---------------------------------------------------------------------------

(defparameter +settings-schema+
  (schemastery:schema-object
   (list :provider (schemastery:schema-required (schemastery:schema-string))
         :model (schemastery:schema-required (schemastery:schema-string))
         :reasoning-effort (schemastery:schema-string)))
  "The default model settings section: a route and a model, plus an optional effort.

The two routes are required because a section is merged over the composition
entry: a stored section that names neither would leave nothing to resolve, and one
naming either inherits the other.  The effort carries no default, so a section that
drops it re-inherits none.")

(defconfig-view selection-config
    (:documentation
     "The default-model section, as an object.

The composition entry and the settings section are both wire plists; this is the
typed view the service reads, so the selection constructor never touches them."
     :schema +config-schema+
     :schema-documentation
     "The composition entry's shape: the route and model a deployment ships with.")
  (provider :type :string :required t)
  (model :type :string :required t)
  ;; The effort belongs to a stored settings section only; the composition entry
  ;; never declares it, so the view carries it but the schema does not.
  (reasoning-effort :schema :none))

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %assert-config (config)
  "Refuse CONFIG when the schema reports an issue, and answer it.

The source plugin's CONFIG slot ran this before activation.  ACTIVATE calls it
first, so an unusable composition entry mounts nothing and the refusal keeps the
framework's VALIDATION-ERROR shape."
  (multiple-value-bind (validated issues) (validate-config config)
    (declare (ignore validated))
    (when issues
      (error 'cordis:validation-error :issues issues)))
  config)

;;; ---------------------------------------------------------------------------
;;; The selection
;;; ---------------------------------------------------------------------------

(defun %selection (settings)
  "SETTINGS projected onto the Agent-facing selection.

A detached plist: the constructor builds a fresh one each call, so a consumer
cannot reach back into the resolved section."
  (let ((config (make-selection-config settings)))
    (make-model-selection :provider (selection-config-provider config)
                          :model (selection-config-model config)
                          :reasoning-effort (selection-config-reasoning-effort config))))

;;; ---------------------------------------------------------------------------
;;; The settings section
;;; ---------------------------------------------------------------------------

(defun %install-settings-section (service settings entry)
  "Install SERVICE's section on SETTINGS, over the composition ENTRY.

Answers the injection fiber whose disposal withdraws the section and re-seeds the
entry.  The section is installed on the injection fiber's own context, with the
service's registration context as OWNER: the registration belongs to the
injection fiber while the fallback check follows the consumer, which is what makes
the composition entry return when the provider detaches."
  (let ((ctx (agent-default-model-service-context service)))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx settings-config)
       (declare (ignore settings-config))
       (settings-install-section
        settings settings-ctx +settings-ns+ +settings-schema+ entry
        (list :set-source (lambda (source)
                            (setf (agent-default-model-service-source service) source))
              ;; Every consumer reads through CURRENT-SELECTION, so no
              ;; registration-level fact needs rebuilding when the document
              ;; changes.
              :on-change (lambda () nil))
        :owner ctx)))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service agent-default-model-service
    (:documentation
     "Owns the default model selection independently of any Host or transport.

CONTEXT is the registration context the injection fiber lives under; SETTINGS is
the optional settings provider the composition supplies, NIL when it has none;
CONFIGURATION is the row's own composition entry.  All three are constructor
arguments, so the service never resolves a service through a context.

The composition entry is the base layer; when a settings provider is mounted its
user layer is read live, and SOURCE tracks whichever is authoritative.  ENTRY is
kept so DEACTIVATE can re-seed the entry after withdrawing the section.
DISPOSERS is what ACTIVATE registered and DEACTIVATE runs in reverse.")
  ((context :initarg :context :reader agent-default-model-service-context)
   (settings :initarg :settings :initform nil
             :reader agent-default-model-service-settings)
   (configuration :initarg :configuration :initform nil
                  :reader agent-default-model-service-configuration)
   (entry :initform nil :accessor agent-default-model-service-entry)
   (injection :initform nil :accessor agent-default-model-service-injection)
   (source :initform nil :accessor agent-default-model-service-source)
   (disposers :initform '() :accessor agent-default-model-service-disposers)))

(defmethod activate ((service agent-default-model-service))
  "Validate the composition entry, then install the settings section if any.

The entry is the fallback SOURCE answers before — and again after — any settings
provider is attached.  Validation runs before the source is seeded, so a refused
entry registers nothing at all.  The section's injection fiber is kept as a
disposer so DEACTIVATE withdraws it in reverse."
  (let* ((configuration (%assert-config
                         (agent-default-model-service-configuration service)))
         (config (make-selection-config configuration))
         (entry (list :provider (selection-config-provider config)
                      :model (selection-config-model config)))
         (settings (agent-default-model-service-settings service))
         (disposers '()))
    (setf (agent-default-model-service-entry service) entry
          (agent-default-model-service-source service) (lambda () entry))
    (when settings
      (let ((fiber (%install-settings-section service settings entry)))
        (setf (agent-default-model-service-injection service) fiber)
        (push (lambda () (cordis:fiber-dispose fiber)) disposers)))
    (setf (agent-default-model-service-disposers service) (nreverse disposers))
    service))

(defmethod deactivate ((service agent-default-model-service))
  "Withdraw the settings section, then re-seed the composition entry.

Safe after a partial ACTIVATE: the list holds only what landed, and a service
with no provider has nothing to withdraw."
  (dolist (dispose (reverse (agent-default-model-service-disposers service)))
    (funcall dispose))
  (setf (agent-default-model-service-disposers service) '())
  (let ((entry (agent-default-model-service-entry service)))
    (when entry
      (setf (agent-default-model-service-source service) (lambda () entry))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Operations
;;; ---------------------------------------------------------------------------

(defun agent-default-model-current-selection (service)
  "Read SERVICE's current default model selection.

Answers a detached provider, model, and optional reasoning selection."
  (%selection (funcall (agent-default-model-service-source service))))

(defun agent-default-model-save-selection (service next)
  "Save the complete default model selection.

A deployment without a settings provider keeps its composition entry: the write is
skipped rather than failing.  A provider that has detached is treated the same
way — its instance is still a constructor argument, but it no longer owns a
registration to write through."
  (let ((settings (agent-default-model-service-settings service)))
    (when (and settings (not (settings-stopped-p settings)))
      (settings-replace settings +settings-ns+
                        (list* :provider (getf next :provider)
                               :model (getf next :model)
                               (when (getf next :reasoning-effort)
                                 (list :reasoning-effort (getf next :reasoning-effort)))))))
  (values))
