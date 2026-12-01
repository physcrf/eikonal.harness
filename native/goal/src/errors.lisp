;;;; errors.lisp --- the refusal family, re-exported rather than re-authored
;;;;
;;;; Port of the refusal sites of `goal/goal/src/{runtime,fold,index}.ts'.  Every
;;;; condition lives in EIKONAL.HARNESS.GOAL.GOAL and is imported into this
;;;; package's namespace, because the legacy service still signals them: the tree
;;;; row has not been swapped, and a native consumer must be able to catch the
;;;; condition the legacy provider throws.  Two packages spelling the same
;;;; condition would be two classes, and a handler around one would miss the
;;;; other.
;;;;
;;;; The names are therefore imported in PACKAGE.LISP and exported unchanged; no
;;;; condition class is defined here.  The source's nine domain refusals and three
;;;; projection/replay conditions keep the same class, the same `code' slots, and
;;;; the same reports:
;;;;
;;;;   GOAL-ERROR                    the domain base, with a stable CODE
;;;;   GOAL-AGENT-NOT-LIVE-ERROR     the caller's agent is not the live instance
;;;;   GOAL-NOT-FOUND-ERROR          no current goal
;;;;   GOAL-ALREADY-EXISTS-ERROR     a resumable goal blocks replacement
;;;;   GOAL-STALE-REVISION-ERROR     compare-and-set revision mismatch
;;;;   GOAL-INVALID-OBJECTIVE-ERROR  an empty or non-string objective
;;;;   GOAL-INVALID-MAX-ROUNDS-ERROR a non-positive-safe-integer cap
;;;;   GOAL-INVALID-BLOCK-REASON-ERROR a malformed blocker explanation
;;;;   GOAL-INVALID-EDIT-ERROR       an edit naming no replacement field
;;;;   GOAL-INVALID-TRANSITION-ERROR an illegal lifecycle transition
;;;;   GOAL-FOLD-ERROR               one malformed durable goal change
;;;;   GOAL-REPLAY-FAILURE-ERROR     a retained replay failure the host refuses
;;;;   GOAL-PROJECTION-MISSING-ERROR the projection is not registered

(in-package #:eikonal.harness.native.goal)
