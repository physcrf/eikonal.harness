;;;; depth.lisp --- the recursion budget a parent passes to its children
;;;;
;;;; Port of `packages/subagent/subagent/src/depth.ts'.  Kept apart from the
;;;; service so composition helpers can read it without importing the registry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `AgentOptions.subagentDepth' is a plist member
;;;;     The original's declaration-merged `subagentDepth?: number' is the
;;;;     keyword `:subagent-depth' in the options plist, so presence is a
;;;;     membership test and a stated `false'/'null' is refused as a non-number.
;;;;   A bad depth is a condition, not a `TypeError'
;;;;     `delegationDepthOf' and `assertSubagentMaxDepth' throw `TypeError' and
;;;;     `resolveChildDepth' throws `RangeError'; here each is DEPTH-SHAPE-ERROR
;;;;     carrying the original's sentence.
;;;;   `-0' is not a separate case
;;;;     `Object.is(depth, -0)' exists because a JavaScript `-0' is an integer
;;;;     that `Number.isSafeInteger' admits; the literal -0 is the integer zero
;;;;     here and the float -0.0 is not an integer, so the check cannot arise.

(in-package #:eikonal.harness.subagent.subagent)

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.

A delegation depth above this bound would arrive rounded on the other side of a
persistence boundary, which is what `Number.isSafeInteger' refuses.")

(defun %non-negative-safe-integer-p (value)
  "Whether VALUE is an integer in [0, 2^53-1], the original's safe-integer test."
  (and (integerp value)
       (<= 0 value +max-safe-integer+)))

(defun delegation-depth-of (agent)
  "Read AGENT's delegation depth, treating absence as top-level depth zero.

The persisted session header is authoritative and monotone: the runtime
`:SUBAGENT-DEPTH' option may DEEPEN the count but can never lower it, because a
resumed child arrives with fresh options and counting it from zero would let it
delegate as if it were top-level.  Signals DEPTH-SHAPE-ERROR when a stated
runtime depth is not a non-negative safe integer."
  (let* ((options (agent-options agent))
         (stated (member :subagent-depth options))
         (runtime (getf options :subagent-depth)))
    (when (and stated (not (%non-negative-safe-integer-p runtime)))
      (error 'depth-shape-error
             :message "agent subagentDepth must be a non-negative safe integer"))
    (max (or (session-header-delegation-depth (session-header (agent-session agent))) 0)
         (if stated runtime 0))))

(defun assert-subagent-max-depth (max-depth)
  "Reject a recursion cap that cannot represent an exact delegation depth.

MAX-DEPTH is the optional runtime value to validate; NIL is how an absent cap is
spelled here, and the original's `undefined' is the same case.  Signals
DEPTH-SHAPE-ERROR for any other non-integer, negative, or unsafe value."
  (when max-depth
    (unless (%non-negative-safe-integer-p max-depth)
      (error 'depth-shape-error
             :message "subagent maxDepth must be a non-negative safe integer")))
  max-depth)
