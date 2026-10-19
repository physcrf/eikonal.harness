;;;; model-selection.lisp --- child LLM route selection for the subagent tool
;;;;
;;;; Port of `tool-subagent/src/model-selection.ts'.
;;;;
;;;; The model-facing call may name a child provider, model, and reasoning effort;
;;;; this module resolves those three fields against the configured child
;;;; defaults and the parent's own route, then refuses a route the Session's
;;;; captured policy does not authorize.  Nothing here talks to a provider: the
;;;; exact route is validated through the live LLM runtime's own resolver before
;;;; the child is created, so a route no adapter knows is refused before any
;;;; child exists.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A route is a plist, not a class instance
;;;;     `AllowedModelRoute' is an object with `provider' and `model' members, and
;;;;     the durable policy state is an array of them.  The port's wire and
;;;;     durable model is the plist, so a route is `(:provider … :model …)' and
;;;;     the accessors below are how the code reads one.
;;;;
;;;;   `ReasoningEffortId' is not a brand here
;;;;     Upstream's constructor validates the effort string and brands it.  This
;;;;     port carries an effort as the string it is, and the LLM runtime owns the
;;;;     vocabulary: PREFLIGHT-CHILD-LLM-ROUTE resolves the route through the
;;;;     adapter that will serve it, which is where an unknown effort is refused.
;;;;     The one refusal that belongs at this boundary — an empty string — is
;;;;     ASSERT-NON-EMPTY, exactly as upstream's own check.
;;;;
;;;;   The preflight takes the context, not the service
;;;;     `llm.resolveCallConfig(...)' is a method on the resolved service;
;;;;     LLM-RESOLVE-CALL-CONFIG takes the context because that is what resolves
;;;;     the service (and validates the route against its adapter registration).
;;;;     The caller checks presence first, so a deployment without the LLM
;;;;     service hears why the route cannot be resolved.

(in-package #:eikonal.harness.subagent.tool-subagent)

;;; ---------------------------------------------------------------------------
;;; Routes and their authority
;;; ---------------------------------------------------------------------------

(defun make-allowed-model-route (provider model)
  "One exact child LLM route authorized by a user setting."
  (list :provider provider :model model))

(defun allowed-model-route-provider (route)
  "ROUTE's registered LLM provider id."
  (getf route :provider))

(defun allowed-model-route-model (route)
  "ROUTE's provider-owned exact model id."
  (getf route :model))

(defparameter +allowed-model-route-schema+
  (schemastery:schema-object
   (list :provider (schemastery:schema-required
                    (schemastery:schema-min (schemastery:schema-string) 1))
         :model (schemastery:schema-required
                 (schemastery:schema-min (schemastery:schema-string) 1))))
  "Schema shared by the Host setting and its deployment base.

Both members are required and non-empty, which is the original's
`z.string().min(1).required()' pair; the durable policy schema validates an array
of these, so one shape serves the setting and the log.")

(defun model-route-key (route)
  "Stable identity for one provider/model pair.

The separator is a NUL, so two pairs cannot collide by concatenation: a provider
named \"a\" with model \"b/c\" and one named \"a/b\" with model \"c\" are different
routes and different keys."
  (concatenate 'string
               (allowed-model-route-provider route)
               (string (code-char 0))
               (allowed-model-route-model route)))

(defun assert-allowed-model-routes (routes)
  "Refuse a malformed or duplicate route policy at a durable or configuration
boundary.

ROUTES is a sequence of candidate exact routes; signals when it is not one, when a
candidate is not two non-empty strings, or when two candidates name the same
provider/model pair.  Answers ROUTES unchanged."
  (unless (vectorp routes)
    (error "subagent model selection requires an array of routes"))
  (let ((seen '()))
    (loop for candidate across routes
          do (unless (and (consp candidate)
                          (stringp (allowed-model-route-provider candidate))
                          (stringp (allowed-model-route-model candidate))
                          (plusp (length (allowed-model-route-provider candidate)))
                          (plusp (length (allowed-model-route-model candidate))))
               (error "subagent model selection requires non-empty provider and model ids"))
             (let ((key (model-route-key candidate)))
               (when (member key seen :test #'equal)
                 (error "subagent model selection repeats route \"~a/~a\""
                        (allowed-model-route-provider candidate)
                        (allowed-model-route-model candidate)))
               (push key seen))))
  routes)

;;; ---------------------------------------------------------------------------
;;; The model's request
;;; ---------------------------------------------------------------------------

(defun has-delegation-model-request (request)
  "Whether a call explicitly selects any child LLM value.

REQUEST is a plist holding only the route fields the model stated, so presence is
the answer: a stated empty string is a value this asks about, and its refusal is
ASSERT-NON-EMPTY's."
  (and (or (member :provider request)
           (member :model request)
           (member :reasoning-effort request))
       t))

(defun %assert-non-empty (value field)
  "Refuse an empty model-facing route VALUE for FIELD at the tool JSON boundary."
  (when (and (stringp value) (zerop (length value)))
    (error "child LLM `~a` must be non-empty" field)))

(defun %plist-set (plist key value)
  "PLIST with KEY bound to VALUE, keeping the order its members already have.

An absent KEY joins last, which is what `{...base, ...override}' does to the
members the override adds; `(setf (getf ...) ...)' would push them onto the front
and reverse the insertion order the original's object literal carries."
  (let ((tail (loop for cell on plist by #'cddr
                    when (eq (car cell) key) return cell)))
    (if tail
        (progn (setf (cadr tail) value) plist)
        (append plist (list key value)))))

(defun %merge-options (layers)
  "The last stated value of each key across LAYERS, as one plist.

Upstream's `{...base, ...override}': an absent member leaves the earlier layer's
value alone, a stated one replaces it where it stands, and a newly stated member
follows every member the earlier layers stated.  The replacement has to happen at
the key's own position because GETF answers a plist's first occurrence, so an
appended override would never be read."
  (let ((merged '()))
    (dolist (layer layers)
      (loop for (key value) on layer by #'cddr
            do (setf merged (%plist-set merged key value))))
    merged))

(defun requested-agent-options (parent-options configured request enabled)
  "Merge model-supplied selection fields over configured child defaults.

PARENT-OPTIONS supplies missing child values.  CONFIGURED is the tool instance's
own child defaults.  REQUEST is the model-facing route override.  ENABLED says
whether this definition permits model-facing selection at all.

Provider and model form one route and must be supplied together.  Changing that
route without an effort clears the configured route-owned effort, so the newly
selected model resolves its own default instead of inheriting an effort chosen for
another model.  Answers the child's Agent options, preserving omission when no
layer contributes one."
  (if (not (has-delegation-model-request request))
      configured
      (progn
        (unless enabled
          (error "child model selection is disabled for this tool instance"))
        (%assert-non-empty (getf request :provider) "provider")
        (%assert-non-empty (getf request :model) "model")
        (%assert-non-empty (getf request :reasoning-effort) "reasoning_effort")
        (when (not (eq (null (getf request :provider)) (null (getf request :model))))
          (error "child LLM `provider` and `model` must be supplied together"))
        (let* ((baseline-provider (or (and configured (agent-options-provider configured))
                                      (agent-options-provider parent-options)))
               (baseline-model (or (and configured (agent-options-model configured))
                                   (agent-options-model parent-options)))
               (requested-provider (getf request :provider))
               (route-changed (and requested-provider
                                   (or (not (equal requested-provider baseline-provider))
                                       (not (equal (getf request :model) baseline-model))))))
          ;; The configured layer minus its effort, used only when the route moved
          ;; without the model naming a replacement effort.
          (let ((base (if (and configured route-changed (null (getf request :reasoning-effort)))
                          (let ((stripped (copy-list configured)))
                            (remf stripped :reasoning-effort)
                            stripped)
                          configured)))
            ;; The later layer replaces a stated member rather than appending a
            ;; second pair: a plist may hold duplicate keys, and GETF answers the
            ;; first, so an appended override would never be read.
            (%merge-options (list base
                                  (append
                                   (when requested-provider
                                     (list :provider requested-provider
                                           :model (getf request :model)))
                                   (when (getf request :reasoning-effort)
                                     (list :reasoning-effort (getf request :reasoning-effort)))))))))))

(defun assert-allowed-model-selection (policy parent-options requested request)
  "Enforce a settings-owned route list at the operation that creates the child.

POLICY is the selection authority captured for this Session, or NIL for the
fixed-route definition.  Pure inheritance stays outside the policy because no
model-facing choice occurred; any explicit route or effort field must resolve to
an allowed route."
  (when (and policy (has-delegation-model-request request))
    (let ((provider (or (and requested (agent-options-provider requested))
                        (agent-options-provider parent-options)))
          (model (or (and requested (agent-options-model requested))
                     (agent-options-model parent-options))))
      (unless (and provider model)
        (error "cannot select child LLM values without an effective provider and model"))
      (unless (some (lambda (route)
                      (and (equal (allowed-model-route-provider route) provider)
                           (equal (allowed-model-route-model route) model)))
                    (getf policy :routes))
        (error "child LLM route \"~a/~a\" is not allowed for this Session" provider model)))))

(defun has-configured-llm-selection (options)
  "Whether configured Agent OPTIONS require route validation before delegation.

A configured provider, model, or effort all mean the effective route cannot be
known without the adapter that owns it."
  (and options
       (or (agent-options-provider options)
           (agent-options-model options)
           (agent-options-reasoning-effort options))
       t))

(defun delegation-model-request (arguments)
  "The model-facing route fields ARGUMENTS states, as a request plist.

Only stated fields are carried: HAS-DELEGATION-MODEL-REQUEST asks presence, and
an omitted field must not read as a stated NIL.  A tool whose schema omits a field
never sees it here, and the registry's validator admits undeclared keys, so the
fields this reads are the interface's own three."
  (let ((request '()))
    (dolist (pair '(("provider" . :provider)
                    ("model" . :model)
                    ("reasoning_effort" . :reasoning-effort)))
      (multiple-value-bind (value present) (json-object-field arguments (car pair))
        (when present
          (setf request (append request (list (cdr pair) value))))))
    request))

(defun %context-get-optional (ctx name)
  "Read service NAME as the original's `ctx.get(name)' does, or NIL.

The read is rooted: `ctx.get' consults the global service store, while a plugin
context's own lookup resolves only what its inject list declares — so a nested
runtime context asking for a Host service has to reach the root, which is the
convention EIKONAL.HARNESS.FS.TOOL-FS already follows for the LLM service.  A missing name
answers NIL on a root context rather than signalling."
  (cordis:context-get (cordis:context-root ctx) name :strict nil))

;;; ---------------------------------------------------------------------------
;;; The preflight
;;; ---------------------------------------------------------------------------

(defun preflight-child-llm-route (ctx parent-options requested signal
                                  &optional (inherit-parent-reasoning-effort t))
  "Resolve an effective child route through its live adapter before the child is
created.

CTX is the context whose LLM service owns provider lookup, exact-model metadata,
effort validation, and adapter defaults.  PARENT-OPTIONS are the values a child
inherits; REQUESTED the values after request/config merging.  SIGNAL is the
tool-call cancellation signal.  INHERIT-PARENT-REASONING-EFFORT says whether an
omitted effort may inherit from the parent route, which a provider with its own
static route defaults forbids: that route's effort belongs to that provider."
  (let ((provider (or (and requested (agent-options-provider requested))
                      (agent-options-provider parent-options)))
        (model (or (and requested (agent-options-model requested))
                   (agent-options-model parent-options))))
    (unless (and provider model)
      (error "cannot select child LLM values without an effective provider and model"))
    (let* ((route-changed (or (not (equal provider (agent-options-provider parent-options)))
                              (not (equal model (agent-options-model parent-options)))))
           (effort (or (and requested (agent-options-reasoning-effort requested))
                       (and inherit-parent-reasoning-effort
                            (not route-changed)
                            (agent-options-reasoning-effort parent-options)))))
      (llm-resolve-call-config
       ctx
       (append (list :provider provider :model model)
               (when effort (list :reasoning-effort effort)))
       signal)
      nil)))
