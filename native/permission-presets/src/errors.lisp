;;;; errors.lisp --- the refusals this module shares with its anchor
;;;;
;;;; The source module authors eight condition classes under
;;;; PERMISSION-PRESETS-ERROR: the two reserved table names, the unconfined
;;;; executor, the unmatched composition default, the missing projection, the
;;;; unknown preset, the duplicate Auto integration, and a persisted Auto without
;;;; a live integration.  Every consumer of the port matches them by the names in
;;;; EIKONAL.HARNESS.INTERACTION.PERMISSION-PRESETS.  A migration that re-authored
;;;; them in this package would create two CLOS classes with one spelling, and a
;;;; handler written against the legacy name would no longer catch a native
;;;; refusal.
;;;;
;;;; They are therefore imported from the legacy module (see PACKAGE.LISP) and
;;;; re-exported there, not copied.  This file remains in the component list
;;;; because it is the place a reader looks for the family, and because the
;;;; native service signals exactly these classes from
;;;; %SERVICE-REQUIREMENT, INITIALIZE-INSTANCE, %SPEC-OF, %PERMISSION-STATE, and
;;;; %PIN-INITIAL-PERMISSION (all in INDEX.LISP).
;;;;
;;;; The source wording is unchanged, so a surface that rendered the legacy
;;;; report renders the native one:
;;;;
;;;;   custom-name-reserved     "permission: \"custom\" is reserved for the derived
;;;;                              not-a-preset state and cannot name a table entry"
;;;;   auto-name-reserved       "permission: \"auto\" is reserved and cannot name a
;;;;                              configured preset"
;;;;   unconfined-executor      "permission: the mounted bash executor does not
;;;;                              confine (no sandboxMode) — ..."
;;;;   default-preset-unmatched "permission: composed sandbox and approval defaults
;;;;                              match no preset; configure defaultPreset explicitly"
;;;;   projection-missing       "permission: permissions session projection is not
;;;;                              registered"
;;;;   unknown-preset           "permission: unknown preset \"<name>\" (known: ...)"
;;;;   auto-already-registered  "permission: preset \"auto\" is already registered"
;;;;   auto-without-integration "permission: cannot restore preset \"auto\" without
;;;;                              its active integration"
;;;;
;;;; The conditions are owned by the legacy anchor until the tree row is swapped;
;;;; when it retires, the definitions move here with their one identity.

(in-package #:eikonal.harness.native.permission-presets)
