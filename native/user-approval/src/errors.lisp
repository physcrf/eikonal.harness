;;;; errors.lisp --- the refusal family the native module shares with its anchor
;;;;
;;;; The source module authors two condition classes, USER-APPROVAL-ERROR's
;;;; INVALID-APPROVAL-POLICY-ERROR and the base itself, and every consumer of the
;;;; port matches them by the names in
;;;; EIKONAL.HARNESS.INTERACTION.USER-APPROVAL.  A migration that re-authored them
;;;; here would create two CLOS classes with one spelling, and a handler written
;;;; against the legacy name would no longer catch a native refusal.
;;;;
;;;; They are therefore imported from the legacy module (see PACKAGE.LISP) and
;;;; re-exported here, not copied.  This file remains in the component list
;;;; because it is the place a reader looks for the family, and because the
;;;; native service signals exactly these classes from SET-APPROVAL-POLICY and
;;;; RESOLVE-CONFIGURATION (both in INDEX.LISP).
;;;;
;;;; The source wording is unchanged, so a surface that rendered the legacy
;;;; report renders the native one:
;;;;
;;;;   invalid-approval-policy   "approval policy must be one of \"ask\" or
;;;;                              \"never\""
;;;;
;;;; The conditions are owned by the legacy anchor until the tree row is swapped;
;;;; when it retires, the definitions move here with their one identity.

(in-package #:eikonal.harness.native.user-approval)
