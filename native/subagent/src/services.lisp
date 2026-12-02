;;;; services.lisp --- the collaboration services a composition hands the seam
;;;;
;;;; The source service reached every neighbour through `ctx.get(...)': the
;;;; settings provider, the live Agent registry, the session store, the tool and
;;;; prompt registries, the two rosters, the sandbox/approval policy owners, the
;;;; attachment store, the working directory, persistence, the session query
;;;; engine, the durable projection cache, the LLM registry, and the background
;;;; job registry.  A native service takes those as constructor arguments instead,
;;;; so the composition decides where each one lives and no body resolves a
;;;; service from the tree.
;;;;
;;;; One bundle object rather than eighteen positional arguments: the same value
;;;; threads through the one-shot driver, the continuation manager, the Activation
;;;; registry, and the child composition, and a deployment states only the
;;;; collaborators it mounts (an absent optional member is NIL, the documented
;;;; degrade).

(in-package #:eikonal.harness.native.subagent)

(defstruct (subagent-services
            (:constructor make-subagent-services
                (&key settings agents sessions tool-runtime system-prompt
                      agent-presets permission-presets sandbox-policy approval
                      attachments working-directory persistence session-query
                      projection-cache projections llm jobs)))
  "The neighbour services one subagent runtime is composed with.

Every member is an instance the composition supplies, or NIL when the deployment
mounts none.  The required members are checked where they are required — the
listing needs its store and projections, a continuable child needs its Agent
registry and persistence — so a partial bundle still mounts the operations it can
serve.  JOBS is used by the one-shot background tool only."
  (settings nil :read-only t)
  (agents nil :read-only t)
  (sessions nil :read-only t)
  (tool-runtime nil :read-only t)
  (system-prompt nil :read-only t)
  (agent-presets nil :read-only t)
  (permission-presets nil :read-only t)
  (sandbox-policy nil :read-only t)
  (approval nil :read-only t)
  (attachments nil :read-only t)
  (working-directory nil :read-only t)
  (persistence nil :read-only t)
  (session-query nil :read-only t)
  (projection-cache nil :read-only t)
  (projections nil :read-only t)
  (llm nil :read-only t)
  (jobs nil :read-only t))
