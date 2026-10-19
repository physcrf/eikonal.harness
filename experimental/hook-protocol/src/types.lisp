;;;; types.lisp --- dialect-neutral hook vocabulary
;;;;
;;;; Port of `packages/experimental/hook-protocol/src/types.ts': the decoded
;;;; outcome a hook process produces, the configured command-hook shape, and one
;;;; matcher group.
;;;;
;;;; Differences from the original:
;;;;   Structures instead of interfaces
;;;;     Every member is optional because a hook may exercise any subset; a struct
;;;;     slot initialised to NIL says "absent" for strings, booleans, and objects
;;;;     alike, which mirrors the original's `undefined'.
;;;;   Decisions are keywords
;;;;     `:approve', `:block', `:allow', `:deny', `:ask', or NIL for "no explicit
;;;;     decision".

(in-package #:eikonal.harness.experimental.hook-protocol)

(defstruct (hook-output (:constructor make-hook-output
                            (&key exit-code stderr stdout continue stop-reason
                                  decision reason hook-event-name additional-context
                                  system-message updated-input)))
  "The dialect-neutral outcome one hook produced.

Every member is optional: a hook may state any subset, and the bridge decides
which are meaningful for its hook point."
  (exit-code nil)
  (stderr "" :type string)
  (stdout "" :type string)
  (continue nil)
  (stop-reason nil)
  (decision nil)
  (reason nil)
  (hook-event-name nil)
  (additional-context nil)
  (system-message nil)
  (updated-input nil))

(defstruct (command-hook (:constructor make-command-hook (&key command timeout-sec)))
  "One configured command hook: the command line and an optional timeout."
  (command "" :type string)
  (timeout-sec nil))

(defstruct (matcher-group (:constructor make-matcher-group (&key matcher hooks)))
  "A matcher pattern plus the command hooks it selects."
  (matcher nil)
  (hooks '()))
