;;;; preparation.lisp --- ownership of one unpublished session
;;;;
;;;; Port of packages/core/session/src/preparation.ts.
;;;;
;;;; A session is built in two steps: PREPARE validates the id, the working
;;;; directory, and the seed and constructs the object, and ENTER publishes it.
;;;; Between the two the session is unpublished, and a provider — a cache of
;;;; reusable sessions, say — may hold state that keeps it usable.  A preparation
;;;; is the lifetime of that state: disposing it releases the state exactly once,
;;;; and publication may consume it first, which makes the release a no-op.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `Symbol.dispose' is SESSION-PREPARATION-DISPOSE
;;;;     The original implements the explicit-resource-management protocol, so a
;;;;     `using' declaration disposes it at the end of a block.  A Common Lisp
;;;;     caller calls the function, or wraps it in UNWIND-PROTECT.
;;;;   Disposal is synchronous, and idempotent, as upstream states
;;;;     Nothing here is awaited, so there is no quiescence promise for racing
;;;;     callers to share.

(in-package #:eikonal.harness.native.session)

(defstruct (session-preparation (:constructor %make-session-preparation (session release)))
  "One exact unpublished session and the provider state that keeps it usable.

Disposal is synchronous and idempotent.  A provider decides whether releasing
returns the session to a cache or discards it; publication may consume that state
before disposal, which makes the callback a no-op."
  (session nil)
  (release nil)
  (released nil))

(defun make-session-preparation (session &optional release)
  "Wrap an unpublished SESSION in one preparation lifetime.

RELEASE, when supplied, is a function of no arguments that drops whatever
provider-owned state keeps SESSION usable; it runs at most once, when the
preparation is disposed."
  (%make-session-preparation session release))

(defun session-preparation-dispose (preparation)
  "Release PREPARATION's provider state, once.

The first call runs the release callback; later calls do nothing.  A preparation
whose session was published still disposes normally — the callback is the
provider's chance to notice that its state was consumed."
  (unless (session-preparation-released preparation)
    (setf (session-preparation-released preparation) t)
    (let ((release (session-preparation-release preparation)))
      (when release (funcall release))))
  nil)
