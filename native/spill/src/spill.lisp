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
;;;; Four differences from the original:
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
;;;;   The class is a plain native service, not a `cordis:service'
;;;;     The source's abstract constructor passes the string `'spillStore'` to the
;;;;     Service constructor and every backend subclasses it.  Here SPILL-STORE is
;;;;     a DEFINE-SERVICE class: a backend implements the SAVE-TEXT generic
;;;;     directly, and one implementation per tree key is a property of the
;;;;     composition's `:provide' step.  The service key is
;;;;     +SPILL-STORE-SERVICE-NAME+.
;;;;
;;;;   ACTIVATE owns a disposer stack
;;;;     The abstract seam registers nothing of its own, so ACTIVATE resets the
;;;;     list and DEACTIVATE runs it reversed.  A backend that registers something
;;;;     keeps the same contract, including a partial ACTIVATE that must roll back.

(in-package #:eikonal.harness.native.spill)

;;; ---------------------------------------------------------------------------
;;; The service key
;;; ---------------------------------------------------------------------------

(defconstant +spill-store-service-name+ 'spill-store
  "The name the spill store is provided under, as a context key.

The source registers every backend under the literal `'spillStore'`, so a
consumer resolves that one name whatever the implementation is called.  This is
the native package's own SPILL-STORE symbol — the same symbol that names the
class — so re-homing the key and the class keeps the source's single spelling.
The compat adapter's `:provide' alist maps a backend's native service name onto
this exact object.")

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

(define-service spill-store
    (:documentation
     "Abstract spill storage service, provided to the surrounding tree as
`spill-store' (+SPILL-STORE-SERVICE-NAME+).

Subclass it, implement SAVE-TEXT, and mount the subclass as one native service.
One implementation per tree key: the compat adapter's provide fails on a
duplicate, which is the same one-implementation-per-context rule the source got
from Cordis' duplicate-service guard.

A native backend's own service name is what the native context knows it by, so
the adapter's `:provide' entry maps that name onto +SPILL-STORE-SERVICE-NAME+;
two native backends may coexist in one native context, and only the tree key is
shared.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty.

Semantics every implementation must honor:

  - SAVE-TEXT persists the full content verbatim and returns an opaque locator,
    the exact byte length, and model-facing retrieval guidance.
  - Storage is scoped by the request's owner session.  The backend chooses a
    private, not world-readable location and a collision-free name derived from,
    never equal to, the caller's suggested name.
  - SAVE-TEXT signals on a real storage failure (permissions, a full device, an
    unavailable backend).  The caller decides how to degrade; the spill policy
    treats a failure as best-effort and keeps the inline result.")
  ((disposers :initform '() :accessor spill-store-disposers)))

(defmethod activate ((store spill-store))
  "Start STORE and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete backend that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which
is what makes a partial ACTIVATE safe to roll back."
  (setf (spill-store-disposers store) '())
  store)

(defmethod deactivate ((store spill-store))
  "Run every disposer STORE owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete backend's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (spill-store-disposers store)))
    (funcall dispose))
  (setf (spill-store-disposers store) '())
  (values))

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
