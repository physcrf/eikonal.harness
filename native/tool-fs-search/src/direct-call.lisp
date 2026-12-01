;;;; direct-call.lisp --- the shared top-level-call gate for result spill
;;;;
;;;; Port of `fs/tool-fs-search/src/direct-call.ts'.  Both tools spill a complete
;;;; capped result only when the call is still their own successful top-level call
;;;; and no downstream policy replaced either projection, so one predicate decides
;;;; it for both.
;;;;
;;;; One difference from the original:
;;;;
;;;;   `undefined' is a second value
;;;;     `acceptedDirectCallValue' returns `JsonValue | undefined'.  Here NIL is a
;;;;     legal JSON value, so the accepted value and the refusal would be the same
;;;;     value; the caller reads the second value instead.

(in-package #:eikonal.harness.native.tool-fs-search)

(defun accepted-direct-call-value (registry tool exec result decision)
  "Return two values: the canonical value this call may project, and whether it may.

REGISTRY is the tool registry the native service was constructed with.  TOOL is
the exact registered definition whose value may be projected.  The canonical value
is projected only when the composed downstream DECISION accepted without replacing
the content or the value, the call is a direct top-level call of this same tool,
the RESULT succeeded, and TOOL still owns the name at EXEC's agent scope —
otherwise the second value is NIL and the caller defers to DECISION.

The two projections are compared by identity, as the original's `!==` does."
  (if (and (eq (getf decision :kind) :accept)
           (not (member :content decision))
           (not (member :value decision))
           (null (execution-parent exec))
           (equal (execution-name exec) (json-object-field tool "name"))
           (null (getf result :is-error))
           (eq (tool-runtime-get registry
                                 (execution-name exec)
                                 (execution-agent exec))
               tool))
      (values (getf result :value) t)
      (values nil nil)))
