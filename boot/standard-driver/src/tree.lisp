;;;; tree.lisp --- the standard mode's two faces as data
;;;;
;;;; The standard mode's composition is `packages/bundle/base/cordis.patch.yml'
;;;; (the host face) plus `packages/preset/agent-presets/presets/standard/
;;;; agent.cordis.yml' (the agent face).  Both are YAML overlays whose rows name
;;;; npm packages and whose `disabled' members are JavaScript expressions; a host
;;;; here mounts a configuration that is Lisp data and is read, never loaded, so
;;;; the rows are built in code and written to a file that
;;;; EIKONAL.HARNESS.NATIVE.HOST:MOUNT-TREE mounts as data; a hosted rule is
;;;; HOST:DEFINE-HOSTED-SERVICE and reads its dependencies with HOST:HOST-SERVICE.
;;;;
;;;; The one rule this file exists to state: **the host face is the base tree as
;;;; the mode bundle leaves it, not the base tree.**  `bundle/web-app` carries a
;;;; `disabled: true' block whose rows are exactly the per-session rows the agent
;;;; face re-mounts (the tools, the prompt section, the plan and compaction rows);
;;;; mounting both faces whole would provide each of those services twice and fail
;;;; every one of them with a duplicate-service error.  The reduction cut the
;;;; web-app bundle, so the driver states that block itself and takes the base
;;;; rows it does not disable.  See log.md §4.7.
;;;;
;;;; Divergences: docs/PORT-DIFF.md §2 boot.standard-driver (why, not how).

(in-package #:eikonal.harness.boot.standard-driver)

;;; ---------------------------------------------------------------------------
;;; Shared face helpers
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-persona-prefix+ "You are a coding agent powered by the {{model}} model."
  :test #'equalp
  :documentation "The persona text a tree states when its configuration names none.")

(defun persona-prefix (config)
  "The persona text for CONFIG: its `:PERSONA-PREFIX', else the default.

A deployment replaces the text per tree rather than editing the profile: the
host `system-prompt' row and the preset's `persona' row both read it, so they
cannot drift apart."
  (or (driver-config-persona-prefix (ensure-driver-config config))
      +default-persona-prefix+))

;;; The faces live in TREE-HOST.LISP and TREE-AGENT.LISP (RH2.6 split); this file
;;; keeps the persona text both faces use.
