;;;; index.lisp --- the declarative row and the subagent composition seam
;;;;
;;;; Port of packages/preset/agent-preset-integration/src/index.ts and
;;;; packages/preset/agent-preset/src/index.ts, folded into one native system
;;;; because they serve one capability: a preset declaration is registered with
;;;; the registry, and the registry is what a subagent's composition reads.
;;;;
;;;; The subagent runtime reads a session's agent preset through two generic
;;;; functions, so a deployment may supply the roster without the runtime
;;;; depending on it.  This system is that deployment for the port: the generics
;;;; are authored here, in native form, and specialize on the native registry.
;;;; No method reaches a legacy package, and no transitional method hands a
;;;; legacy instance to a native protocol.
;;;;
;;;; The `preset-standard' row declares one child-plugin list.  The row carries
;;;; no Agent of its own: it hands its definition to the `agentPresets' registry,
;;;; which activates the composition under a registry-owned scope and keeps the
;;;; revision alive for however long declaring Agents use it.  The row owns the
;;;; registration, so unloading it unregisters the definition.
;;;;
;;;; Differences from the source:
;;;;
;;;;   Entry-group expressions stay literal
;;;;     The service never interprets the row's `plugins' configuration; it hands
;;;;     the whole definition to the registry, whose loader owns the child rows.
;;;;   The plugin tail is a native service
;;;;     `cordis:defplugin-class agent-preset-plugin' with its `:inject' and
;;;;     `:config' slots becomes AGENT-PRESET-INTEGRATION-SERVICE: the registry,
;;;;     the registration context, and the row's configuration are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE validates the configuration, registers the definition, and
;;;;     keeps the idempotent unregister as its disposer; DEACTIVATE runs every
;;;;     disposer in reverse and is safe after a partial ACTIVATE.
;;;;   The schema refusal is a named condition
;;;;     The source signalled a plain ERROR; AGENT-PRESET-CONFIGURATION-ERROR
;;;;     carries the issue list and a stable code.
;;;;   `context-effect' is a disposer list
;;;;     The source's registration was a context effect on the row's fiber.  A
;;;;     native service owns its registrations directly: ACTIVATE pushes the
;;;;     unregister function and DEACTIVATE calls it, which is the same
;;;;     "unregister when this row unloads" contract.

(in-package #:eikonal.harness.native.agent-preset-integration)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +agent-preset-integration-service-name+
    'agent-preset-integration-service
  :test #'eq
  :documentation
  "The name the row's service registers under, as a native context key.

The row provides nothing back to the tree, so the name is only the identity a
composition lists as a dependency; the registry is reached by
+AGENT-PRESETS-SERVICE-NAME+, which this package imports from the native registry
so both name the same symbol.")

;;; ---------------------------------------------------------------------------
;;; The row's configuration
;;; ---------------------------------------------------------------------------

(defparameter +agent-preset-config-schema+
  (schemastery:schema-object
   (list :id (schemastery:schema-required
              (schemastery:schema-min (schemastery:schema-string) 1))
         :name (schemastery:schema-string)
         :description (schemastery:schema-string)
         :order (schemastery:schema-number)
         ;; The registry validates each row's structure; the loader owns the
         ;; individual plugin schemas, so this is an opaque array.
         :plugins (schemastery:schema-required
                   (schemastery:schema-array (schemastery:schema-any)))))
  "The row's configuration shape: identity, display fields, and its child plugins.")

(defun validate-config (config)
  "Validate CONFIG against the row's schema, answering the validated configuration.

Signals AGENT-PRESET-CONFIGURATION-ERROR on the first schema issue, so a
malformed row refuses to load instead of registering a half-formed definition."
  (multiple-value-bind (output issues)
      (schemastery:schema-validate +agent-preset-config-schema+ config)
    (when issues
      (error 'agent-preset-configuration-error :issues issues))
    output))

;;; ---------------------------------------------------------------------------
;;; The subagent composition seam
;;; ---------------------------------------------------------------------------
;;; A deployment supplies the roster by specializing these generics, which is
;;; how the subagent runtime reads a preset without depending on the registry.
;;; The default methods are the registry's own operations.

(defgeneric agent-presets-composed-preset (presets ctx)
  (:documentation
   "The preset identity CTX runs under, or NIL in a preset-free composition.")
  (:method (presets ctx) (declare (ignore presets ctx)) nil))

(defgeneric agent-presets-compose-from (presets child-ctx parent-ctx)
  (:documentation
   "Compose CHILD-CTX by joining the exact revision PARENT-CTX retains.")
  (:method (presets child-ctx parent-ctx)
    (declare (ignore presets child-ctx parent-ctx)) nil))

(defgeneric agent-presets-mount (presets child-ctx agent-preset)
  (:documentation
   "Compose CHILD-CTX from the explicit preset AGENT-PRESET.")
  (:method (presets child-ctx agent-preset)
    (declare (ignore presets child-ctx agent-preset)) nil))

(defmethod agent-presets-composed-preset
    ((presets agent-preset-registry) ctx)
  "The preset CTX runs under, read from the registry's live bindings."
  (agent-preset-registry-composed-preset presets ctx))

(defmethod agent-presets-compose-from
    ((presets agent-preset-registry) child-ctx parent-ctx)
  "Compose CHILD-CTX by joining the exact revision PARENT-CTX retains."
  (agent-preset-registry-compose-from presets child-ctx parent-ctx))

(defmethod agent-presets-mount
    ((presets agent-preset-registry) child-ctx agent-preset)
  "Compose CHILD-CTX from the explicit preset AGENT-PRESET."
  (agent-preset-registry-mount presets child-ctx agent-preset))

;;; ---------------------------------------------------------------------------
;;; The row's service
;;; ---------------------------------------------------------------------------

(define-service agent-preset-integration-service
    (:documentation
     "The native service the `preset-standard' row mounts.

REGISTRY is the `agentPresets' registry instance and CONFIGURATION the row's own
configuration plist; both are constructor arguments.  CONTEXT is the registration
context the definition mounts under, or NIL to use the registry's own owner.  The
service registers the definition in ACTIVATE and keeps the idempotent unregister
as its disposer; DISPOSERS is what DEACTIVATE runs in reverse.

A plain DEFINE-SERVICE class, not a `cordis:service': the adapter provides no
service key back to the tree, and the row's registration is the only effect.")
  ((registry :initarg :registry
             :reader agent-preset-integration-service-registry)
   (context :initarg :context :initform nil
            :reader agent-preset-integration-service-context)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :accessor agent-preset-integration-service-configuration)
   (disposers :initform '()
              :accessor agent-preset-integration-service-disposers)))

(defmethod activate ((service agent-preset-integration-service))
  "Validate the row's configuration, then register its definition.

The definition is unregistered when the row unloads: the unregister function the
registry answers is the disposer.  A refused configuration signals before the
registry is touched, so a malformed row leaves no half-formed definition."
  (let* ((configuration (validate-config
                         (agent-preset-integration-service-configuration service)))
         (registry (agent-preset-integration-service-registry service))
         (context (agent-preset-integration-service-context service)))
    (setf (agent-preset-integration-service-configuration service) configuration
          (agent-preset-integration-service-disposers service) '())
    (let ((unregister (agent-preset-registry-register
                       registry configuration :context context)))
      (setf (agent-preset-integration-service-disposers service)
            (list unregister))
      service)))

(defmethod deactivate ((service agent-preset-integration-service))
  "Run every registration's disposer, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is a no-op and the unregister
function is itself idempotent."
  (dolist (dispose (reverse
                    (agent-preset-integration-service-disposers service)))
    (funcall dispose))
  (setf (agent-preset-integration-service-disposers service) '())
  (values))
