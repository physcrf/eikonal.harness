;;;; types.lisp --- the actor seam the policy narrows
;;;;
;;;; Port of @deepseek-ai/dsh-fs-observation-policy (src/types.ts).
;;;;
;;;; The provider vocabulary — a target, a version, a write intent, an edit
;;;; request — is re-used from EIKONAL.HARNESS.FS.FS; this package owns only the observed-state
;;;; owner structure on top of it.
;;;;
;;;; One difference from the original:
;;;;
;;;;   The structural narrowing is a generic function
;;;;     `FsObservationActor` is a structural type: `{agent?: {session?: object}}`.
;;;;     TypeScript narrows the opaque `object` actor the `fs/*` events carry with
;;;;     a cast, which a consumer never sees; a Common Lisp port has no such cast,
;;;;     so the narrowing is one generic function whose default method reads the
;;;;     port's structural view of a tool execution — a plist.  A tool layer whose
;;;;     execution context is a CLOS object writes a method instead of reshaping
;;;;     its actor, and the seam stays in one place either way.

(in-package #:eikonal.harness.fs.fs-observation-policy)

(defgeneric fs-observation-owner (actor)
  (:documentation
   "The observed-state owner ACTOR names, or NIL when none can be derived.

The owner is normally the active agent session, held only as an opaque identity:
this package never reads any of its fields, and the recorded state is dropped
when the owner is collected.

The default methods read the port's structural view of a tool execution, the
counterpart of the original's `actor.agent?.session`: a plist actor of the shape

  (:agent (:session OWNER))

answers OWNER, and an actor with no :AGENT, an :AGENT that is not a plist, or a
:SESSION of NIL answers NIL.  An actor of another shape is a tool layer that
writes a method.

NIL means the caller cannot be credited with a prior observation: such a call
reads freely but cannot satisfy the write or edit prior-observation policy.")
  (:method ((actor t))
    (declare (ignore actor))
    nil)
  (:method ((actor list))
    (let ((agent (getf actor :agent)))
      (and (consp agent) (getf agent :session)))))
