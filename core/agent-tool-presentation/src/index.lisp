;;;; index.lisp --- the agent-plane presentation-selector row
;;;;
;;;; Port of @deepseek-ai/dsh-agent-tool-presentation (src/index.ts).
;;;;
;;;; One row a preset carries to say which form of its tools the model sees.
;;;; The tool registry stays on the host plane; what this row owns is the
;;;; presentation — it declares it for the mounting SCOPE, which is the preset's
;;;; standing mount, so the declaration covers every agent joined to that preset
;;;; and a PTC-mode preset runs beside native ones in one process.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The three exports and the schema are one DEFPLUGIN
;;;;     `export const name', `export const inject', and `apply(ctx, config)' are
;;;;     one Cordis plugin here, whose name symbol's hyphenated form is the id a
;;;;     configuration row writes.  `export const Config' becomes the same macro's
;;;;     `:config', the validator the framework runs before the body.
;;;;
;;;;   The mode is required by the schema
;;;;     `z.union([...]).required()' becomes `SCHEMA-REQUIRED' around the union,
;;;;     so an omitted mode is refused at mount rather than defaulted: the
;;;;     deployment default is what a preset without this row already gets, so an
;;;;     omitted value would mean the row was composed for nothing.
;;;;
;;;;   `ctx.tools.presentAs(mode)' names the registry by its service
;;;;     The port's service is a value a context resolves by name, so the call is
;;;;     TOOL-RUNTIME-PRESENT-AS on the registry read through CTX.  Its disposer
;;;;     is discarded: the declaration is registered through CTX's own fiber and
;;;;     therefore unwinds with this row, which is the same lifetime the original
;;;;     relies on from the effect it registers.
;;;;
;;;;   The runtime wait is CONTEXT-INJECT, and its context inherits the scope
;;;;     `ctx.inject(['ptcRuntime'], cb)' becomes CONTEXT-INJECT over the service
;;;;     name; the callback context is a child of this row's, so the scope this
;;;;     row declares for is still the one it resolves.
;;;;
;;;;   The runtime service key is `ptc-runtime'
;;;;     A service is matched by its symbol, so the original's `ptcRuntime' string
;;;;     would answer a different key here; the name comes from the package that
;;;;     provides the service instead.

(in-package #:eikonal.harness.core.agent-tool-presentation)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :mode
         (schemastery:schema-required
          (schemastery:schema-union
           (mapcar (lambda (mode) (schemastery:schema-const mode))
                   +tool-presentation-modes+)))))
  "The plugin's configuration shape: exactly one required presentation mode.

Required rather than defaulted: a preset without this row already receives the
deployment default, so a row that states no mode was composed for nothing and is
refused where the operator can act instead of silently doing nothing.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun %present (ctx mode)
  "Declare MODE for CTX's scope through the registry CTX reaches."
  (tool-runtime-present-as (cordis:context-get ctx +tool-runtime-service-name+) ctx mode))

(cordis:defplugin-class tool-presentation () ()
  :inject (list +tool-runtime-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin tool-presentation) scope)
  "Declare the tool presentation for every agent this row's scope covers.

`ptc-runtime' is NOT in the inject list: a `native' row must mount in a
deployment that composes no runtime, so the mode-dependent wait is declared in
the body instead.  The wait is the loud failure — an entry still pending on the
runtime is what a preset's activation audit reports as an unusable row, naming
this id, rather than the first prompt assembly stumbling on a missing runtime."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (mode (getf (cordis:lifecycle-plugin-config plugin) :mode)))
    (if (eq mode :native)
        (%present ctx mode)
        (cordis:context-inject
         ctx (list +ptc-runtime-service-name+)
         (lambda (runtime-ctx runtime-config)
           (declare (ignore runtime-config))
           (%present runtime-ctx mode)))))
  nil)
