;;;; errors.lisp --- the refusals the agent registry authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; @deepseek-ai/dsh-agent's src/index.ts and src/types.ts.  The original throws
;;;; an undifferentiated `Error' at every one of them, so the only thing a caller
;;;; can match is the wording.  Each refusal gets a condition class here, the
;;;; collection the sibling modules already performed, and the reports reproduce
;;;; that wording exactly.
;;;;
;;;; These nine sites cannot join EIKONAL.HARNESS.NATIVE.AGENT-LOOP's family: they are this
;;;; module's sentences about its own registry, and that family is named for the
;;;; loop.  A shared base with its subclasses is still the shape every sibling
;;;; module uses, so it is kept.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  AGENT-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' for the reason the
;;;;     sibling modules' files give, and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     Each refusal that names a value the caller needs — the id that clashed,
;;;;     the two ids that disagreed, the class an interface method reached — puts
;;;;     that value in a slot and computes the report from it, which is
;;;;     SESSION-PERSISTENCE's reading: one place a message can be wrong instead
;;;;     of two.  A refusal whose sentence is fixed, like the factory slot's,
;;;;     writes the text into `:report' instead, because it names nothing.
;;;;   The pair that disagreed is ACTUAL and EXPECTED, not two id slots
;;;;     `agent id "…" does not match session id "…"' names the same pair
;;;;     SESSION-HEADER-ID-ERROR does, so it uses that class's two slots rather
;;;;     than inventing names for the sides.

(in-package #:eikonal.harness.native.agent)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition agent-error (error)
  ((code :initarg :code :reader agent-error-code))
  (:documentation
   "Base for every refusal the agent registry authors itself.

CODE is the stable machine-readable tag — `:factory-already-registered',
`:id-mismatch', `:already-registered', `:not-live', `:already-announced',
`:unimplemented-operation' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (agent-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Publishing a factory into the registry
;;; ---------------------------------------------------------------------------

(define-condition factory-already-registered-error (agent-error)
  ()
  (:default-initargs :code :factory-already-registered)
  (:documentation
   "A factory was registered on a registry that already holds one.

The effect owns a single slot, so the second registration is refused rather than
allowed to overwrite.  The sentence names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "an agent factory is already registered"))))

;;; ---------------------------------------------------------------------------
;;; Entering one agent
;;; ---------------------------------------------------------------------------

(define-condition agent-id-mismatch-error (agent-error)
  ((actual :initarg :actual :reader agent-id-mismatch-error-actual)
   (expected :initarg :expected :reader agent-id-mismatch-error-expected))
  (:default-initargs :code :id-mismatch)
  (:documentation
   "An agent's id disagrees with the id of the session it runs on.

ACTUAL is the agent's id and EXPECTED is its session's, each interpolated
exactly as the original interpolated it.  The two are one identity in this port,
so a disagreement is a construction fault rather than a recoverable state.")
  (:report (lambda (condition stream)
             (format stream "agent id \"~a\" does not match session id \"~a\""
                     (agent-id-mismatch-error-actual condition)
                     (agent-id-mismatch-error-expected condition)))))

(define-condition agent-already-registered-error (agent-error)
  ((id :initarg :id :reader agent-already-registered-error-id))
  (:default-initargs :code :already-registered)
  (:documentation
   "An id that already has a live entry was entered again.

ID is the clashing id.  This is the authoritative collision boundary: concurrent
create operations may both prepare, and only one exact entry can publish.")
  (:report (lambda (condition stream)
             (format stream "agent \"~a\" is already registered"
                     (agent-already-registered-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; Announcing one agent
;;; ---------------------------------------------------------------------------

(define-condition agent-not-live-error (agent-error)
  ((id :initarg :id :reader agent-not-live-error-id))
  (:default-initargs :code :not-live)
  (:documentation
   "An agent was announced that is not the exact live entry for its id.

ID is the id that was looked up.  The entry identity is the boundary: a stale
lifecycle edge or an already-detached entry cannot be announced.")
  (:report (lambda (condition stream)
             (format stream "agent \"~a\" is not live in this registry"
                     (agent-not-live-error-id condition)))))

(define-condition agent-already-announced-error (agent-error)
  ((id :initarg :id :reader agent-already-announced-error-id))
  (:default-initargs :code :already-announced)
  (:documentation
   "An agent was announced a second time, or a creation listener re-entered the
announcement.

ID is the announcing entry's id.  The announcement is marked before the dispatch
precisely so a listener cannot recursively create a second lifecycle edge.")
  (:report (lambda (condition stream)
             (format stream "agent \"~a\" was already announced"
                     (agent-already-announced-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; The initiator scope and the missing factory
;;; ---------------------------------------------------------------------------
;; Four fixed sentences the registry's own entry points report: the initiator
;; scope having been disposed, no initiator being active at all, and no factory
;; having been registered yet.  None names a value, so each class holds none and
;; writes the sentence into `:report'.

(define-condition initiator-scope-disposed-error (agent-error)
  ()
  (:default-initargs :code :initiator-scope-disposed)
  (:documentation
   "Every initiator entry point reports this once the scope is disposed.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "agent initiator scope is disposed"))))

(define-condition no-initiator-error (agent-error)
  ()
  (:default-initargs :code :no-initiator)
  (:documentation
   "REQUIRE-INITIATOR reports this outside an initiator boundary.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "no initiating agent is active"))))

(define-condition no-agent-factory-error (agent-error)
  ()
  (:default-initargs :code :no-agent-factory)
  (:documentation
   "CREATE and RESUME report this before a factory is registered.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "no agent factory registered (load an agent-loop plugin)"))))

;;; ---------------------------------------------------------------------------
;;; The interface methods nothing overrides
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (agent-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "An interface method was called on a subject that implements nothing for it.

OBJECT-CLASS is the class the call reached and OPERATION is the method's name,
each interpolated exactly as the original interpolated it.  The generic defaults
are here so a subject states which methods it does implement by overriding them
and inherits a refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))
