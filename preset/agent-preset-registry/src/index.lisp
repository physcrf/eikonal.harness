;;;; index.lisp --- the agent-preset domain's exported definitions
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/index.ts's registration
;;;; surface.  The registry service, its mount machinery, and the client display
;;;; rendering are later slices; this file composes what the domain publishes
;;;; today so a consumer imports one package.
;;;;
;;;; Differences from the original:
;;;;
;;;;   No service yet
;;;;     `AgentPresetRegistry' (a Typert Remote service) arrives with the mount
;;;;     machinery; the definitions here are its storage and validation layer, and
;;;;     this file answers them as one package surface.

(in-package #:eikonal.harness.preset.agent-preset-registry)
