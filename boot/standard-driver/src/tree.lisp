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
;;;; Differently from the original:
;;;;
;;;;   Rows name this port's plugins, not npm packages
;;;;     Each row's plugin is the name the port registers, taken from the
;;;;     registry a loaded image carries (log.md §4.7 lists the mapping).  A row
;;;;     whose upstream package has no plugin here, or whose `disabled' expression
;;;;     could only be true, is not carried and is listed in +OMITTED-*-ROWS+ with
;;;;     its reason.
;;;;   The `!!js' values are resolved by the driver, not by the loader
;;;;     Upstream evaluates `process.cwd()', `process.env', and `dshHomePath()' in
;;;;     the loader's expression scope.  This port resolves them once in
;;;;     RESOLVE-CONFIG, which is what a host states, and writes concrete strings
;;;;     into the file — the same reading the minimal driver records.
;;;;   The agent face's realm groups are mounted as plain groups
;;;;     `planning' and `compaction' carry `isolate:' maps so that several presets
;;;;     can be mounted at once, each with its own instance of the same service.
;;;;     The reduced driver mounts exactly one preset, so the group structure is
;;;;     kept — it is what the preset declares — and the realms are not, because
;;;;     there is no second instance for them to separate.  Nothing else in either
;;;;     face provides `planMode', `compaction', or `toolResultPruner', so the
;;;;     rows cannot collide in the root realm.
;;;;   The two cuts are not restated per row
;;;;     The delegation group and the workflow family are dropped whole, and their
;;;;     host rows with them; the disabled `skill-badge', `tool-ralph', and
;;;;     `tool-plugin-manager' rows are left out.  +OMITTED-*-ROWS+ names every one
;;;;     of them, so a reader can tell a deliberate omission from an oversight.

(in-package #:eikonal.harness.boot.standard-driver)

;;; ---------------------------------------------------------------------------
;;; Row construction
;;; ---------------------------------------------------------------------------

(defun row (id name &optional config &key inject)
  "One loader entry option plist.

CONFIG is omitted when absent, so a row without configuration is exactly what the
upstream bundle's bare `- id:' line is.  INJECT names the services the row's
activation must wait for; a native service reads host services from its rule, so
it states them here the way a plugin stated its own inject list."
  (append (list :id id :name name)
          (when config (list :config config))
          (when inject (list :inject inject))))

(defun group (id children &optional isolate)
  "One nested group entry holding CHILDREN, with ISOLATE as its realm map.

`group' is the name the port's loader registers its container plugin under; a
group's `:config' is the entry list it mounts rather than a plugin's settings.
ISOLATE is the alist of service name to T (or a label) the group's rows publish
into, which is what keeps two mounted presets from colliding on those names."
  (append (list :id id :name "group" :group t)
          (when isolate (list :isolate isolate))
          (list :config children)))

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
;;; keeps the row constructors both faces use.
