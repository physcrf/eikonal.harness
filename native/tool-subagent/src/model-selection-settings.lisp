;;;; model-selection-settings.lisp --- the Host opt-in for model-selectable delegation
;;;;
;;;; Port of `tool-subagent/src/model-selection-settings.ts'.
;;;;
;;;; One Host-scope service owns the user preference a new top-level Session
;;;; samples when it receives delegation tools: whether such a Session may choose
;;;; the child route, and which exact routes it may choose.  A session snapshots
;;;; the decision once, so a later settings change never rebuilds a running
;;;; Session's definitions — which is why the section's `onChange' hook does
;;;; nothing here.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A service, spelled the way this port spells services
;;;;     `class … extends Service { super(ctx, 'subagentModelSelection') }' is
;;;;     CORDIS:DEFSERVICE with `:PROVIDE 'SUBAGENT-MODEL-SELECTION' — a keyword
;;;;     symbol, because a context resolves a service name by identity and the
;;;;     upstream string is camelCase.  The constructor's work is an
;;;;     `INITIALIZE-INSTANCE :AFTER' method, which is where this port builds every
;;;;     service's owned state.
;;;;
;;;;   The settings section is installed through the port's own seam
;;;;     `ctx.settings.installSection(...)' is SETTINGS-INSTALL-SECTION, whose
;;;;     `:SET-SOURCE' hook receives a thunk answering the authoritative value and
;;;;     whose `:OWNER' is the consuming service's context.

(in-package #:eikonal.harness.native.tool-subagent)

(alexandria:define-constant +subagent-model-selection-namespace+ "subagent-model-selection"
  :test #'equalp
  :documentation "The settings section this service installs, the original's own string.")

(defconstant +subagent-model-selection-service-name+ 'subagent-model-selection
  "The service name this plugin's settings owner registers under.

A context resolves a name by identity, so a symbol of another package's spelling
would never reach the registration; see eikonal.harness.native.compaction-basic for the
same reasoning about the LLM service's name.")

(defun make-subagent-model-selection-schema ()
  "One schema for the stored preference and its deployment base.

The original writes the same shape twice, once for the settings clients and once
for the deployment `Config'; a fresh node per call keeps the two from sharing a
mutable dictionary."
  (schema-object
   (list :enabled (schema-default (schema-boolean) nil)
         :allowed-models
         (schema-default
          (schema-array +allowed-model-route-schema+)
          (vector)))))

(defparameter +subagent-model-selection-settings-schema+
  (make-subagent-model-selection-schema)
  "The preference schema served to settings clients.")

(defparameter +subagent-model-selection-config-schema+
  (make-subagent-model-selection-schema)
  "The deployment base for the preference.")

(defun validate-subagent-model-selection (value)
  "Refuse a preference no delegation definition could honour.

VALUE is a plist with `:ENABLED' and `:ALLOWED-MODELS'; an enabled preference with
no route authorizes a selection nobody may make, so it is refused at the boundary
that accepted it rather than at every delegation."
  (let ((routes (or (getf value :allowed-models) (vector))))
    (assert-allowed-model-routes routes)
    (when (and (getf value :enabled) (zerop (length routes)))
      (error "enabled subagent model selection requires at least one allowed model")))
  value)

(defun validate-model-selection-config (config)
  "Validate CONFIG against the service's schema, for its CONFIG slot."
  (schema-validate +subagent-model-selection-config-schema+ config))

(define-service subagent-model-selection-config
    (:documentation
     "The Host's model-selection preference, registered as the
`subagent-model-selection' service.

The composition entry is the base layer: while a settings provider is present the
authoritative value comes from the user document layered over it, and losing the
provider falls back to the entry.  Consumers snapshot per Session.

CONTEXT is the registration context the section is installed on, SETTINGS the
optional settings provider instance, and CONFIGURATION the row's base entry.  All
three are constructor arguments, so no body resolves a service out of the tree.")
  ((context :initarg :context :reader subagent-model-selection-config-context)
   (settings :initarg :settings :initform nil
             :reader subagent-model-selection-config-settings)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :reader subagent-model-selection-config-configuration)
   (source :initform nil :accessor subagent-model-selection-config-source)
   (disposers :initform '() :accessor subagent-model-selection-config-disposers)))

(defun subagent-model-selection-config-entry (service)
  "The base preference SERVICE's row states, schema-defaulted."
  (let ((config (or (subagent-model-selection-config-configuration service) '())))
    (list :enabled (and (getf config :enabled) t)
          :allowed-models (or (getf config :allowed-models) (vector)))))

(defmethod initialize-instance :after ((service subagent-model-selection-config)
                                       &key &allow-other-keys)
  "Validate the composition entry, then own it until ACTIVATE replaces the source."
  (validate-subagent-model-selection
   (subagent-model-selection-config-entry service))
  nil)

(defmethod activate ((service subagent-model-selection-config))
  "Own the entry, then layer the settings provider over it while one is present."
  (unless (subagent-model-selection-config-context service)
    (error "native subagent-model-selection-config requires :CONTEXT"))
  (let* ((ctx (subagent-model-selection-config-context service))
         (entry (subagent-model-selection-config-entry service)))
    (validate-subagent-model-selection entry)
    (setf (subagent-model-selection-config-source service) (lambda () entry)
          (subagent-model-selection-config-disposers service) '())
    (let ((settings (subagent-model-selection-config-settings service)))
      (when settings
        (let ((scope (cordis:context-plugin
                ctx (lambda (&rest arguments)
                      (declare (ignore arguments))
                      nil))))
          (setf (subagent-model-selection-config-disposers service)
                (list (lambda () (cordis:fiber-dispose scope))))
          (settings-install-section
           settings (cordis:fiber-ctx scope)
           +subagent-model-selection-namespace+
           +subagent-model-selection-settings-schema+ entry
           (list :set-source
                 (lambda (source)
                   (setf (subagent-model-selection-config-source service) source))
                 :validate #'validate-subagent-model-selection
                 ;; Consumers snapshot per Session, so a settings update never
                 ;; rebuilds the tool definitions of a Session that is already
                 ;; running.
                 :on-change (lambda () nil))
           :owner ctx))))
    service))

(defmethod deactivate ((service subagent-model-selection-config))
  (dolist (dispose (subagent-model-selection-config-disposers service))
    (funcall dispose))
  (setf (subagent-model-selection-config-disposers service) '()
        (subagent-model-selection-config-source service) nil)
  (values))

(defun subagent-model-selection-current (service)
  "Read a detached selection preference for the next eligible Session composition.

Answers `(:ENABLED … :ALLOWED-MODELS …)' with its own route plists, so a caller
cannot reach the authoritative value through the answer."
  (let ((current (funcall (subagent-model-selection-config-source service))))
    (list :enabled (and (getf current :enabled) t)
          :allowed-models (map 'vector #'copy-list
                               (or (getf current :allowed-models) (vector))))))
