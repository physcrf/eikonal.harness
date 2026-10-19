;;;; index.lisp --- the registry's methods on the subagent composition seam
;;;;
;;;; The subagent runtime reads a session's agent preset through two generic
;;;; functions, so a deployment may supply the roster without the runtime
;;;; depending on it (`child-agent.lisp' states the same seam).  This system is
;;;; that deployment for the port: it specializes both generics on the ported
;;;; registry, which is why it depends on the runtime and the registry rather
;;;; than the other way around.
;;;;
;;;; Methods are the whole content: the registry already owns what an Agent
;;;; composes and which revision a child joins, so nothing is reimplemented here.

(in-package #:eikonal.harness.preset.agent-preset-integration)

(defmethod eikonal.harness.subagent.subagent:agent-presets-composed-preset
    ((presets agent-preset-registry) ctx)
  "The preset CTX runs under, read from the registry's live bindings."
  (agent-preset-registry-composed-preset presets ctx))

(defmethod eikonal.harness.subagent.subagent:agent-presets-compose-from
    ((presets agent-preset-registry) child-ctx parent-ctx)
  "Compose CHILD-CTX by joining the exact revision PARENT-CTX retains."
  (agent-preset-registry-compose-from presets child-ctx parent-ctx))

(defmethod eikonal.harness.subagent.subagent:agent-presets-mount
    ((presets agent-preset-registry) child-ctx agent-preset)
  "Compose CHILD-CTX from the explicit preset AGENT-PRESET."
  (agent-preset-registry-mount presets child-ctx agent-preset))
