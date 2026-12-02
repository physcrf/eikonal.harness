;;;; index.lisp --- the agent-preset domain's exported definitions
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/index.ts's registration
;;;; surface.  The registry service, its mount machinery, and the client display
;;;; rendering compose the domain and publish one package surface, so a consumer
;;;; imports one package.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service lives in SERVICE.LISP
;;;;     `AgentPresetRegistry' (a Typert Remote service) is the native
;;;;     AGENT-PRESETS-SERVICE; the definitions here are its storage and
;;;;     validation layer, and the package answers all of them together.
