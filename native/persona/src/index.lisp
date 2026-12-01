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
;;;;   `includeRuntimeContext ?? true` is a presence test
;;;;     `!(config.includeRuntimeContext ?? true)' falls back only on `undefined',
;;;;     and NIL is also this model's `false`, so the fallback asks whether the key
;;;;     is HELD rather than reading it.  The schema declares the same default the
;;;;     original declares, so a real load fills the key; the fallback serves the
;;;;     programmatic `register-persona' path.

(in-package #:eikonal.harness.native.persona)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :prefix (schemastery:schema-required (schemastery:schema-string))
         :suffix (schemastery:schema-default (schemastery:schema-string) "")
         :complete (schemastery:schema-default (schemastery:schema-boolean) nil)
         :include-runtime-context (schemastery:schema-default (schemastery:schema-boolean) t)))
  "The persona row's configuration shape.

`:PREFIX' is required; `:SUFFIX' defaults to the empty string, `:COMPLETE' to
false, and `:INCLUDE-RUNTIME-CONTEXT' to true.  The schemastery default mechanism
keeps an explicitly stated false, so a deployment can shadow the suffix away or
opt out of runtime context without the default turning it back on.")

(defun check-config (config)
  "Validate CONFIG against the row's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The row
;;; ---------------------------------------------------------------------------

(defun %runtime-context-suppressed-p (config)
  "Whether CONFIG opts out of dynamic runtime-context snapshots.

The original's `!(config.includeRuntimeContext ?? true)': a missing key defaults to
true (do not suppress), and only an explicitly stated false suppresses.  NIL is
also this model's false, so the default is a presence test."
  (if (member :include-runtime-context config)
      (null (getf config :include-runtime-context))
      nil))

(defun register-persona (ctx prompts config)
  "Register the persona prefix and suffix sections for CTX's scope; answer the disposers.

CTX is an agent scope context; an unscoped context collides with the prompt
registry's own persona registration and rejects.  PROMPTS is the prompt registry
instance.  CONFIG carries the prefix, suffix, and complete-prompt policy."
  (let ((disposers '()))
    (format *error-output* "~&PERSONA prompts=~s ctx=~s config=~s~%" prompts ctx config)
    (push (system-prompt-section
     prompts ctx
            (list* :name +persona-prefix-section+
                   :order (system-prompt-get-section-order prompts :deployment-persona-prefix)
                   :text (getf config :prefix)
                   (when (getf config :complete)
                     (list :complete t))))
          disposers)
    (push (system-prompt-section
           prompts ctx
           (list :name +persona-suffix-section+
                 :order (system-prompt-get-section-order prompts :deployment-persona-suffix)
                 :text (or (getf config :suffix) "")))
          disposers)
    (when (%runtime-context-suppressed-p config)
      (push (system-prompt-suppress-runtime-context prompts ctx) disposers))
    (nreverse disposers)))

(define-service persona-service
    (:documentation
     "The persona row: a scope's prefix and suffix prompt sections.

CONTEXT is the agent scope the sections belong to and PROMPTS the registry they
register with; both are injected by the composition root.")
  ((context :initarg :context :reader persona-service-context)
   (prompts :initarg :prompts :reader persona-service-prompts)
   (configuration :initarg :configuration :reader persona-service-configuration)
   (disposers :initform '() :accessor persona-service-disposers)))

(defmethod activate ((service persona-service))
  (setf (persona-service-disposers service)
        (register-persona (persona-service-context service)
                          (persona-service-prompts service)
                          (persona-service-configuration service)))
  service)

(defmethod deactivate ((service persona-service))
  (dolist (dispose (reverse (persona-service-disposers service)))
    (funcall dispose))
  (setf (persona-service-disposers service) '())
  (values))
