;;;; index.lisp --- the default model selection service
;;;;
;;;; Port of @deepseek-ai/dsh-agent-default-model (src/index.ts).
;;;;
;;;; The default model selection for an Agent created without one.  It owns the
;;;; selection independently of any Host or transport: a composition entry that
;;;; stays usable with no settings provider, and a user layer read live the
;;;; moment one is mounted.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The class is a DEFSERVICE
;;;;     `export default class … extends Service', its `static Config', and
;;;;     `super(ctx, 'agentDefaultModel')' are one DEFSERVICE here: the class name
;;;;     is the plugin, `:config' is the validator the framework runs, and
;;;;     `:provide' is the service name the class registers under.
;;;;
;;;;   `ReasoningEffortId' is the string itself
;;;;     The original brands the effort with a phantom type.  A brand has no
;;;;     run-time counterpart, so the selection carries the effort string the
;;;;     store already holds.
;;;;
;;;;   A selection is a plist built by the agent package
;;;;     `currentSelection()' answers an object literal upstream; here it is the
;;;;     plist EIKONAL.HARNESS.CORE.AGENT's constructor builds, which is the same shape the
;;;;     logged request header carries and the loop compares against.
;;;;
;;;;   The settings section is installed on the injection fiber
;;;;     `ctx.inject(['settings'], …)' becomes CONTEXT-INJECT, and the section is
;;;;     installed with the consumer as its OWNER: the registration belongs to the
;;;;     injection fiber while the fallback check follows this service, which is
;;;;     what makes the composition entry return when the provider detaches.
;;;;
;;;;   An absent provider is a reflection-store read
;;;;     `this.ctx.get('settings')?.replace(…)' reads the reflection store, which
;;;;     answers NIL when nothing provides the service — the closest the port has
;;;;     to the original's optional call.
;;;;
;;;;   The service name is hyphenated
;;;;     `agentDefaultModel' is spelled `agent-default-model', as this port spells
;;;;     every camelCase service name.

(in-package #:eikonal.harness.core.agent-default-model)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(defconstant +default-model-service-name+ 'agent-default-model
  "The name this service registers under, as a context key.

See EIKONAL.HARNESS.CORE.TOOLS's +TOOL-RUNTIME-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context matches a service by the caller's own
symbol, so the name is one exported symbol every consumer imports.")

(defparameter +settings-ns+ "agent-default-model"
  "The settings namespace this service's section is stored under.

The service's own name, which is also the section key a user's settings document
shows.  A DEFPARAMETER rather than a DEFCONSTANT because the value is a string.")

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

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider (schemastery:schema-required (schemastery:schema-string))
         :model (schemastery:schema-required (schemastery:schema-string))))
  "The composition entry's shape: the route and model a deployment ships with.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defun %optional-service (ctx name)
  "The service NAME as CTX reads it from the reflection store, or NIL when absent."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx name))

(defclass selection-config ()
  ((provider :initarg :provider :initform nil :reader selection-config-provider)
   (model :initarg :model :initform nil :reader selection-config-model)
   (reasoning-effort :initarg :reasoning-effort :initform nil
                     :reader selection-config-reasoning-effort))
  (:documentation
   "The default-model section, as an object.

The composition entry and the settings section are both wire plists; this is the
typed view the service reads, so the selection constructor never touches them."))

(defun selection-config-p (value)
  "Whether VALUE is a SELECTION-CONFIG."
  (typep value 'selection-config))

(defun make-selection-config (settings)
  "Read SETTINGS (object or plist) into a SELECTION-CONFIG."
  (if (selection-config-p settings)
      settings
      (make-instance 'selection-config
                     :provider (json-object-field settings :provider)
                     :model (json-object-field settings :model)
                     :reasoning-effort (json-object-field settings :reasoning-effort))))

(defun %selection (settings)
  "SETTINGS projected onto the Agent-facing selection.

A detached plist: the constructor builds a fresh one each call, so a consumer
cannot reach back into the resolved section."
  (let ((config (make-selection-config settings)))
    (make-model-selection :provider (selection-config-provider config)
                          :model (selection-config-model config)
                          :reasoning-effort (selection-config-reasoning-effort config))))

(cordis:defservice agent-default-model-config (cordis:service)
    ((source :initform nil :accessor %source))
  :config #'validate-config
  :provide +default-model-service-name+
  :documentation
  "Owns the default model selection independently of any Host or transport.

The composition entry is the base layer; when a settings provider is mounted its
user layer is read live, and the source thunk tracks whichever is authoritative.")

(defmethod initialize-instance :after ((service agent-default-model-config) &key &allow-other-keys)
  "Seed the composition entry, then install the settings section when one is reachable.

The entry is the fallback SOURCE answers before — and again after — any settings
provider is attached.  The section is installed on the injection fiber, with this
service as the owner whose unload suppresses the fallback."
  (let* ((ctx (cordis:service-ctx service))
         (config (make-selection-config (cordis:service-config service)))
         (entry (list :provider (selection-config-provider config)
                      :model (selection-config-model config))))
    (setf (%source service) (lambda () entry))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx settings-config)
       (declare (ignore settings-config))
       (settings-install-section
        (cordis:context-get settings-ctx 'settings)
        settings-ctx +settings-ns+ +settings-schema+ entry
        (list :set-source (lambda (source) (setf (%source service) source))
              ;; Every consumer reads through CURRENT-SELECTION, so no
              ;; registration-level fact needs rebuilding when the document
              ;; changes.
              :on-change (lambda () nil))
        :owner ctx)))))

(defun agent-default-model-current-selection (service)
  "Read SERVICE's current default model selection.

Answers a detached provider, model, and optional reasoning selection."
  (%selection (funcall (%source service))))

(defun agent-default-model-save-selection (service next)
  "Save the complete default model selection.

A deployment without a settings provider keeps its composition entry: the write is
skipped rather than failing."
  (let ((settings (%optional-service (cordis:service-ctx service) 'settings)))
    (when settings
      (settings-replace settings +settings-ns+
                        (list* :provider (getf next :provider)
                               :model (getf next :model)
                               (when (getf next :reasoning-effort)
                                 (list :reasoning-effort (getf next :reasoning-effort)))))))
  (values))