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
;;;;     upstream's `defservice' with its `:config' validator, its `:provide' key,
;;;;     and the a context lookup in its operations becomes
;;;;     AGENT-DEFAULT-MODEL-SERVICE: the registration context, the optional
;;;;     settings provider, and the row's composition entry are constructor
;;;;     arguments.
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
  (schema-object
   (list :provider (schema-required (schema-string))
         :model (schema-required (schema-string))
         :reasoning-effort (schema-string)))
  "The default model settings section: a route and a model, plus an optional effort.

The two routes are required because a section is merged over the composition
entry: a stored section that names neither would leave nothing to resolve, and one
naming either inherits the other.  The effort carries no default, so a section that
drops it re-inherits none.")

(defconfig selection-config
  ((provider
    :type :string
    :required t
    :documentation "The default route's provider id.")
   (model
    :type :string
    :required t
    :documentation "The default route's exact model id.")
   ;; The effort belongs to a stored settings section only; the composition entry
   ;; never declares it, so the native projection omits it.
   (reasoning-effort
    :type :string
    :schema :none
    :documentation "The default route's reasoning effort, or NIL for none.")))

(defun %selection-config-plist (configuration)
  "Answer CONFIGURATION's fields as the plist the activation reads.

CONFIGURATION is a SELECTION-CONFIG built by the composition entry; a raw plist
passes through.  A NIL-valued member is omitted, so an absent component stays
absent rather than becoming a stated null."
  (if (not (typep configuration 'selection-config))
      configuration
      (let ((provider (selection-config-provider configuration))
            (model (selection-config-model configuration))
            (effort (selection-config-reasoning-effort configuration)))
        (append (when provider (list :provider provider))
                (when model (list :model model))
                (when effort (list :reasoning-effort effort))))))

(defun %assert-config (configuration)
  "Refuse CONFIGURATION when the schema reports an issue, and answer the plist
the activation reads.

CONFIGURATION is the SELECTION-CONFIG the composition entry built; a raw plist is
accepted for a direct caller.  The source plugin's CONFIG slot ran this before
activation, so an unusable deployment mounts nothing and the refusal keeps the
framework's VALIDATION-ERROR shape."
  (let ((config (%selection-config-plist configuration)))
    (multiple-value-bind (validated issues)
        (schema-validate selection-config-native-schema config)
      (declare (ignore validated))
      (when issues
        (error 'validation-error :issues issues)))
    config))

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
    (host:context-inject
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
    (:requires
     (list 'eikonal.harness.native.settings:settings)
     :mixins disposable-service-mixin
     :documentation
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
   (source :initform nil :accessor agent-default-model-service-source)))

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
        (push (lambda () (host:fiber-dispose fiber)) disposers)))
    (service-add-disposers service (reverse disposers))
    service))

(defmethod deactivate ((service agent-default-model-service))
  "Withdraw the settings section, then re-seed the composition entry.

Safe after a partial ACTIVATE: the list holds only what landed, and a service
with no provider has nothing to withdraw."
  (call-next-method)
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
