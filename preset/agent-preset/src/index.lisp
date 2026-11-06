;;;; index.lisp --- the declarative preset plugin
;;;;
;;;; Port of packages/preset/agent-preset/src/index.ts.
;;;;
;;;; One `agent-preset' row in an ordinary Cordis composition declares a child
;;;; plugin list.  The row carries no Agent ownership of its own: it hands its
;;;; definition to the `agentPresets' registry, which activates the composition
;;;; under a registry-owned scope and keeps the revision alive for however long
;;;; declaring Agents use it.  The row's own fiber owns the registration, so
;;;; unloading it unregisters the definition.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Entry-group expressions stay literal
;;;;     The original brands the plugin with `EntryGroup.key' so the loader leaves
;;;;     its `plugins' list uninterpreted; the port brands a plugin by making it a
;;;;     CORDIS-LOADER:ENTRY-CARRIER, which this plugin is.
;;;;   Registration is a context effect
;;;;     `Service.init' yields the disposer in the original; here the plugin makes
;;;;     one context effect whose cleanup is that disposer, which is the same
;;;;     "unregister when this row unloads" contract.

(in-package #:eikonal.harness.preset.agent-preset)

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
  "Validate CONFIG against the row's schema, for the plugin's CONFIG slot.

Signals on the first schema issue, so a malformed row refuses to load instead of
registering a half-formed definition."
  (multiple-value-bind (output issues)
      (schemastery:schema-validate +agent-preset-config-schema+ config)
    (when issues
      (error "invalid agent-preset configuration: ~{~a~^; ~}"
             (mapcar #'first issues)))
    output))

(defun register-definition (ctx config)
  "Register CONFIG's definition with the `agentPresets' registry.

Runs once the registry service is available; the definition is unregistered when
the declaring row's fiber unloads."
  (let ((registry (context-get ctx +agent-presets-service-name+)))
    (let ((unregister (agent-preset-registry-register registry config)))
      (context-effect ctx (lambda () unregister) "agent-preset.definition")
      nil)))

(cordis:defplugin-class agent-preset-plugin () ()
  :inject (list +agent-presets-service-name+)
  :config +agent-preset-config-schema+)

(defmethod cordis:activate ((plugin agent-preset-plugin) scope)
  (declare (ignore scope))
  (register-definition (cordis:lifecycle-plugin-ctx plugin)
                       (cordis:lifecycle-plugin-config plugin)))
