;;;; errors.lisp --- the refusals the sandbox policy home shares with its anchor
;;;;
;;;; The source module authors two condition classes, SANDBOX-POLICY-ERROR's
;;;; WORKSPACE-ROOT-NOT-ABSOLUTE-ERROR and UNREACHABLE-MODE-ERROR, and every
;;;; consumer of the port matches them by the names in
;;;; EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY.  A migration that re-authored them in
;;;; this package would create two CLOS classes with one spelling, and a handler
;;;; written against the legacy name would no longer catch a native refusal.
;;;;
;;;; They are therefore imported from the legacy module (see PACKAGE.LISP) and
;;;; re-exported here, not copied.  This file remains in the component list
;;;; because it is the place a reader looks for the family, and because the
;;;; native service signals exactly these classes from %RESOLVE-WORKSPACE-ROOT
;;;; and RENDER-POLICY-CONTEXT (both in INDEX.LISP).
;;;;
;;;; The source wording is unchanged, so a surface that rendered the legacy
;;;; report renders the native one:
;;;;
;;;;   workspace-root-not-absolute   "sandbox-policy: workspace root must be an
;;;;                                   absolute execution-world path"
;;;;   unreachable-mode              "unreachable sandbox mode: <mode>"
;;;;
;;;; The conditions are owned by the legacy anchor until the tree row is swapped;
;;;; when it retires, the definitions move here with their one identity.

(in-package #:eikonal.harness.native.sandbox-policy)
