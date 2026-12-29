;;;; index.lisp --- a per-agent persona as a composable row
;;;;
;;;; Port of @deepseek-ai/dsh-persona (src/index.ts).
;;;;
;;;; `dsh-system-prompt' owns the global persona as its own config, and registers
;;;; that section unconditionally — so this row is scope-only.  Mounted inside an
;;;; agent preset it shadows the deployment persona for that one session, exactly
;;;; like the per-child persona `dsh-subagent' installs; mounted globally it
;;;; collides with the registry's own registration and fails loud.
;;;;
;;;; That constraint is the reason the row exists.  An agent preset cannot mount
;;;; the prompt registry itself, so without a row of its own a preset could
;;;; change an agent's tools but never its identity.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The prompt registry is an explicit argument, not a `ctx' property
;;;;     The original reads `ctx.systemPrompt'.  There is no traceable proxy
;;;;     here, so the registry is resolved from the registering context with
;;;;     CONTEXT-GET under the service name EIKONAL.HARNESS.CORE.SYSTEM-PROMPT exports — the
;;;;     convention EIKONAL.HARNESS.CORE.TOOLS and EIKONAL.HARNESS.CORE.AGENT-DEFAULT-MODEL follow.
;;;;   `ctx.effect(…)` is the registration call itself
;;;;     Upstream wraps each `ctx.systemPrompt.section(…)' in `ctx.effect' to
;;;;     give the registration a disposal boundary and a label.  The port's
;;;;     SYSTEM-PROMPT-SECTION already registers through SCOPED-LAYERS-EFFECT on
;;;;     CTX's fiber, so the registration and its disposal are one call and no
;;;;     extra effect is written.
;;;;   `apply' is REGISTER-PERSONA
;;;;     The original exports an `apply(ctx, config)' function for a programmatic
;;;;     load.  `apply' is CL:APPLY, which the package lock forbids rebinding, so
;;;;     the entry point is REGISTER-PERSONA; the plugin calls the same function.
;;;;   `config.complete ? { complete: true } : {}` is a conditional member
;;;;     The section record states `:COMPLETE' only when the flag is true, which
;;;;     is the original's spread: an omitted member leaves the section an
;;;;     ordinary one rather than stating a false `complete'.
;;;;   The runtime-context default lives in the DEFCONFIG
;;;;     `!(config.includeRuntimeContext ?? true)' becomes PERSONA-CONFIG's boolean
;;;;     field with default true.  The composition hands the module a validated
;;;;     object, so an omitted key has already resolved to true.

(in-package #:eikonal.harness.native.persona)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defconfig persona-config
  ((prefix
    :type :string :required t
    :documentation "The persona prefix text.")
   (suffix
    :type :string :default ""
    :documentation "The persona suffix text.")
   (complete
    :type :boolean :default nil
    :documentation "Whether the prefix replaces the whole prompt.")
   (include-runtime-context
    :type :boolean :default t
    :documentation
    "Whether dynamic runtime-context snapshots are kept; false suppresses them.")))

;;; ---------------------------------------------------------------------------
;;; The row
;;; ---------------------------------------------------------------------------

(defun register-persona (ctx prompts config)
  "Register the persona prefix and suffix sections for CTX's scope; answer the disposers.

CTX is an agent scope context; an unscoped context collides with the prompt
registry's own persona registration and rejects.  PROMPTS is the prompt registry
instance.  CONFIG is the validated PERSONA-CONFIG carrying the prefix, suffix,
complete-prompt policy, and runtime-context choice."
  (let ((disposers '()))
    (push (system-prompt-section
     prompts ctx
            (list* :name +persona-prefix-section+
                   :order (system-prompt-get-section-order prompts :deployment-persona-prefix)
                   :text (persona-config-prefix config)
                   (when (persona-config-complete config)
                     (list :complete t))))
          disposers)
    (push (system-prompt-section
           prompts ctx
           (list :name +persona-suffix-section+
                 :order (system-prompt-get-section-order prompts :deployment-persona-suffix)
                 :text (persona-config-suffix config)))
          disposers)
    (unless (persona-config-include-runtime-context config)
      (push (system-prompt-suppress-runtime-context prompts ctx) disposers))
    (nreverse disposers)))

(define-service persona-service
    (:requires
     (list eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The persona row: a scope's prefix and suffix prompt sections.

CONTEXT is the agent scope the sections belong to and PROMPTS the registry they
register with; both are injected by the composition root.  CONFIGURATION is the
composition's validated PERSONA-CONFIG.")
  ((context :initarg :context :reader persona-service-context)
   (prompts :initarg :prompts :reader persona-service-prompts)
   (configuration :initarg :configuration :reader persona-service-configuration)))

(defmethod activate ((service persona-service))
  (service-add-disposers
   service
   (register-persona (persona-service-context service)
                     (persona-service-prompts service)
                     (persona-service-configuration service)))
  service)
