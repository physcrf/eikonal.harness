;;;; spill.lisp --- the spill storage vocabulary and its abstract service
;;;;
;;;; Port of @deepseek-ai/dsh-spill (src/types.ts and src/index.ts).
;;;;
;;;; `types.ts` is types only: a branded locator string and four plain data
;;;; interfaces.  A Common Lisp plist carries the same shape, so the accessors
;;;; below are what a reader uses in place of the original's property reads, and
;;;; the shapes are spelled out once here.
;;;;
;;;;   owner          (:session-id "s1")
;;;;   source, tool   (:kind :tool :tool-name "web_fetch" :call-id "c1"
;;;;                   :label "result")
;;;;   source, ref    (:kind :session-reference :session-id "s1" :label "session")
;;;;   save request   (:owner OWNER :source SOURCE :suggested-name "x.txt"
;;;;                   :content "…")
;;;;   artifact       (:locator "…" :bytes 5 :retrieval-hint "…")
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The locator brand is dropped
;;;;     `SpillLocator` is a `Branded<'SpillLocator'>` string and its constructor
;;;;     is an identity cast.  The brand exists so TypeScript refuses a plain
;;;;     string where a locator is expected, and a Common Lisp string is a string,
;;;;     so SPILL-LOCATOR is the identity.  It is kept because it is the name a
;;;;     caller imports and the name the original's tests call.
;;;;
;;;;   The abstract method is a method that signals
;;;;     `abstract saveText` is a compile-time obligation.  Here SAVE-TEXT is a
;;;;     generic function whose method on SPILL-STORE signals, so a backend that
;;;;     forgets to implement it fails at the call rather than at compile time,
;;;;     which is as close as a dynamically typed language comes.
;;;;
;;;;   The service name is pinned by the base class
;;;;     The original passes the string `'spillStore'` to the Service constructor,
;;;;     so `new LocalSpillStore(ctx, config)` registers under that name whatever
;;;;     the subclass is called.  DEFSERVICE would register each class under its
;;;;     own name, so the base class pins the name in an INITIALIZE-INSTANCE
;;;;     :BEFORE method; see the comment on it.

(in-package #:eikonal.harness.spill.spill)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(defun spill-locator (locator)
  "Return LOCATOR, the model-facing handle for one spilled artifact.

A local backend may use a filesystem path, a remote or database backend a URI or
a key.  Consumers render it with the artifact's retrieval hint but do not parse
it.  This is the identity; see the file header for why it is kept anyway."
  locator)

(defun spill-owner-session-id (owner)
  "The session OWNER scopes its storage under."
  (getf owner :session-id))

(defun spill-source-kind (source)
  "The kind of SOURCE, :TOOL or :SESSION-REFERENCE."
  (getf source :kind))

(defun spill-source-tool-name (source)
  "The tool whose result SOURCE describes, or NIL for another kind."
  (getf source :tool-name))

(defun spill-source-call-id (source)
  "The model-issued call id SOURCE's tool result belongs to."
  (getf source :call-id))

(defun spill-source-label (source)
  "The short human label SOURCE carries."
  (getf source :label))

(defun spill-source-session-id (source)
  "The captured session SOURCE names, or NIL for another kind."
  (getf source :session-id))

(defun save-text-spill-owner (request)
  "The owner REQUEST is scoped to."
  (getf request :owner))

(defun save-text-spill-source (request)
  "The producer description REQUEST carries."
  (getf request :source))

(defun save-text-spill-suggested-name (request)
  "The caller-suggested base name REQUEST carries.

It is a hint, never a path: the backend sanitizes it to one safe segment."
  (getf request :suggested-name))

(defun save-text-spill-content (request)
  "The full text REQUEST asks to persist."
  (getf request :content))

(defun spill-ref-locator (ref)
  "The locator REF carries."
  (getf ref :locator))

(defun spill-ref-bytes (ref)
  "How many bytes REF reports."
  (getf ref :bytes))

(defun spill-ref-retrieval-hint (ref)
  "The backend-specific retrieval guidance REF carries."
  (getf ref :retrieval-hint))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice spill-store (cordis:service) ()
  :documentation
  "Abstract spill storage service, registered as the `spill-store` service.

Subclass it, implement SAVE-TEXT, and load the subclass as a plugin.  One
implementation per context: a second load fails, the framework's standard
duplicate-service behavior.

Semantics every implementation must honor:

  - SAVE-TEXT persists the full content verbatim and returns an opaque locator,
    the exact byte length, and model-facing retrieval guidance.
  - Storage is scoped by the request's owner session.  The backend chooses a
    private, not world-readable location and a collision-free name derived from,
    never equal to, the caller's suggested name.
  - SAVE-TEXT signals on a real storage failure (permissions, a full device, an
    unavailable backend).  The caller decides how to degrade; the spill policy
    treats a failure as best-effort and keeps the inline result.")

(defmethod initialize-instance :before ((store spill-store) &key name &allow-other-keys)
  "Pin the name every backend registers under, whether or not it is SPILL-STORE.

The original hardcodes `'spillStore'` in the base constructor, so a subclass that
calls `super` is registered under it no matter what the subclass is called.  A
DEFSERVICE class would instead register under its own name, which would make
LOCAL-SPILL-STORE reachable only as `local-spill-store` and a test double only as
itself.

The name has to be pinned here rather than in an :AFTER method.  CLOS runs :AFTER
methods least-specific first, so SERVICE's own :AFTER — the one that registers —
runs before any :AFTER written on a subclass, which would be too late.  A :BEFORE
method on the base class runs ahead of every :AFTER, and a slot set there is not
overwritten by the slot's initform later in the same INITIALIZE-INSTANCE.

The caller's NAME is read from the keyword arguments rather than from the slot,
because a :BEFORE method runs before the slot initargs are stored, so the slot is
still unbound there.  An explicit :NAME is left alone."
  (unless name
    (setf (cordis:service-name store) 'spill-store)))

(defgeneric save-text (store input)
  (:documentation
   "Persist INPUT's content to a session-scoped spill artifact.

INPUT is a save request plist and the result is an artifact plist.  Signals on a
storage failure.  The method on SPILL-STORE signals unconditionally, which is how
a backend with no implementation reports itself."))

(defmethod save-text ((store spill-store) input)
  "Report that STORE implements nothing, the stand-in for an abstract method."
  (declare (ignore input))
  (error 'unimplemented-save-text-error
         :object-class (class-name (class-of store))))
