;;;; errors.lisp --- the stable failures of the persistence seam
;;;;
;;;; Port of packages/session/session-persistence/src/errors.ts.
;;;;
;;;; One condition per failure a backend or a handle can report, the two format
;;;; refusals every backend shares, and the three the seam's own interface and
;;;; backend-shared storage contract author: a stored log this build cannot
;;;; faithfully interpret is refused, never misread, and the refusal points at
;;;; the raw artifact when the backend keeps one per session.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A condition is its own class
;;;;     Each class upstream carries a `name' string, because a JavaScript error
;;;;     has no class to be caught by; a Common Lisp condition's class is its
;;;;     class, so the names are not ported.  The reader for a field is named
;;;;     after the condition that holds it, the way EIKONAL.HARNESS.UTIL.JSON's JSON-ERROR
;;;;     names its two.
;;;;   The message is a report, not a slot, wherever it is derived
;;;;     Nine of the eleven failures have a message that is a function of their
;;;;     own fields, so it is computed by the report rather than stored beside
;;;;     them — one place a message can be wrong instead of two.  The two that
;;;;     carry a message the caller built keep it in a slot.
;;;;   No root and no `code', unlike the sibling modules' families
;;;;     This file predates the collection: its eight classes are each named for
;;;;     the failure and stand on the bare `error' directly, the way upstream's
;;;;     `errors.ts' defines each as its own class, and the three added here keep
;;;;     that shape.  A `session-persistence-error' root would have to either
;;;;     adopt the eight ported classes — a rewrite of a ported file for no
;;;;     behavioural gain, since the class is already the discriminator upstream's
;;;;     `name' string stood in for — or leave `session-persistence-not-found-error'
;;;;     and its siblings outside a root named for them.
;;;;   `location' is a plist
;;;;     `SessionLocation' is `{kind, path}' with no behaviour, which is what a
;;;;     plist is here.  It is carried, not read: its only use is a diagnostic
;;;;     suffix, and a caller that wants it reads the two keys.

(in-package #:eikonal.harness.session.session-persistence)

;;; ---------------------------------------------------------------------------
;;; Lifecycle failures
;;; ---------------------------------------------------------------------------

(define-condition session-persistence-not-found-error (error)
  ((session-id :initarg :session-id :reader session-persistence-not-found-error-session-id))
  (:documentation
   "The requested Session identity has no durable log visible to this caller.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\" not found"
                     (session-persistence-not-found-error-session-id condition)))))

(define-condition session-already-exists-error (error)
  ((session-id :initarg :session-id :reader session-already-exists-error-session-id))
  (:documentation
   "`create' targeted a Session identity that already exists in this backend.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\" already exists"
                     (session-already-exists-error-session-id condition)))))

(define-condition session-already-owned-error (error)
  ((session-id :initarg :session-id :reader session-already-owned-error-session-id))
  (:documentation
   "A write open found the session already bound to an active write handle.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\" is already owned by an active write handle"
                     (session-already-owned-error-session-id condition)))))

(define-condition session-read-only-error (error)
  ((session-id :initarg :session-id :reader session-read-only-error-session-id)
   (operation :initarg :operation :reader session-read-only-error-operation))
  (:documentation
   "A mutation was called on a read handle.

The operation is named in the report because the two mutations are refused the
same way, and a caller that catches this needs to know which one it tried.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\": ~a is not available on a read handle"
                     (session-read-only-error-session-id condition)
                     (session-read-only-error-operation condition)))))

(define-condition session-ownership-lost-error (error)
  ((session-id :initarg :session-id :reader session-ownership-lost-error-session-id))
  (:documentation
   "A write handle's ownership is permanently gone: its lease expired, a renewal
failed, or the durable ownership record no longer names this handle.

The handle never re-acquires ownership — close it and reopen for write.  Declared
for the cross-process lease layer; the shipped in-process backends never signal
it yet.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\": write ownership was lost; close this handle and reopen"
                     (session-ownership-lost-error-session-id condition)))))

(define-condition session-handle-closed-error (error)
  ((session-id :initarg :session-id :reader session-handle-closed-error-session-id)
   (operation :initarg :operation :reader session-handle-closed-error-operation))
  (:documentation
   "An operation was called on a handle after CLOSE.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\": ~a on a closed handle"
                     (session-handle-closed-error-session-id condition)
                     (session-handle-closed-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; Storage failures
;;; ---------------------------------------------------------------------------

(define-condition session-persistence-corruption-error (error)
  ((message :initarg :message :reader session-persistence-corruption-error-message)
   (cause :initarg :cause :initform nil :reader session-persistence-corruption-error-cause))
  (:documentation
   "Durable session contents failed validation after a successful backend read.

CAUSE is the validation failure this condition replaced, which is where the
detail a user needs lives: the message states which session and that it failed,
and the cause states why.")
  (:report (lambda (condition stream)
             (format stream "~a" (session-persistence-corruption-error-message condition)))))

(define-condition session-format-unsupported-error (error)
  ((message :initarg :message :reader session-format-unsupported-error-message)
   (location :initarg :location :initform nil :reader session-format-unsupported-error-location))
  (:documentation
   "The stored log is intact but this runtime cannot faithfully interpret it: the
header carries an unsupported format version, or an event's type is unknown to
this build.

Distinct from SESSION-PERSISTENCE-CORRUPTION-ERROR — nothing is damaged, and the
raw log remains readable at LOCATION when the backend keeps one artifact per
session.  LOCATION is a `(:kind \"jsonl\" :path \"/…\")' plist, or NIL for a
backend with no per-session artifact; the message already names the path, so a
caller reads it only to do something with the file.")
  (:report (lambda (condition stream)
             (format stream "~a" (session-format-unsupported-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; The refusals the shared storage contract authors
;;; ---------------------------------------------------------------------------

(define-condition stored-session-identity-mismatch-error (error)
  ((requested :initarg :requested
              :reader stored-session-identity-mismatch-error-requested)
   (stored :initarg :stored
           :reader stored-session-identity-mismatch-error-stored))
  (:documentation
   "Stored metadata is not bound to the session identity that was requested.

REQUESTED is the id the caller asked for and STORED the id the header carries.  A
backend that resolved one session's artifact and read another's header would
otherwise answer with a log the caller never asked for.")
  (:report (lambda (condition stream)
             (format stream "stored session identity mismatch: requested \"~a\", header contains \"~a\""
                     (stored-session-identity-mismatch-error-requested condition)
                     (stored-session-identity-mismatch-error-stored condition)))))

(define-condition append-seq-mismatch-error (error)
  ((session-id :initarg :session-id :reader append-seq-mismatch-error-session-id)
   (expected :initarg :expected :reader append-seq-mismatch-error-expected)
   (index :initarg :index :reader append-seq-mismatch-error-index)
   (actual :initarg :actual :reader append-seq-mismatch-error-actual))
  (:documentation
   "An appended batch does not contiguously continue the stored log.

SESSION-ID is the log being appended to, EXPECTED the sequence number the batch's
INDEX-th event must carry, and ACTUAL the number it carries.  Both numbers are
named because a batch that is merely stale and one with a hole in the middle are
different problems.")
  (:report (lambda (condition stream)
             (format stream "append seq mismatch for \"~a\": expected ~d at index ~d, got ~a"
                     (append-seq-mismatch-error-session-id condition)
                     (append-seq-mismatch-error-expected condition)
                     (append-seq-mismatch-error-index condition)
                     (append-seq-mismatch-error-actual condition)))))

;;; ---------------------------------------------------------------------------
;;; The interface methods nothing overrides
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation :reader unimplemented-operation-error-operation))
  (:documentation
   "An interface method was called on a backend or a handle that implements nothing
for it.

OBJECT-CLASS is the class the call reached and OPERATION the method's name, each
interpolated exactly as the original interpolated it.  The generic defaults are
here so a backend or a handle states the methods it does implement by overriding
them and inherits a refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; The shared refusal text
;;; ---------------------------------------------------------------------------

(defun session-format-version-refusal (id version)
  "The stable refusal text for a stored session whose format version this build does not read.

Direction-aware, and shared by load-time checks and by backends that must refuse
BEFORE decoding version-dependent structure: a future format may not satisfy this
build's structural checks at all, and the user must see \"upgrade the harness\",
never \"corrupt\".  The answer carries no raw-log path suffix; the caller that has
one appends it."
  (if (> version +session-format-version+)
      (format nil "session \"~a\" uses log format v~d, but this harness reads only v~d: the log was written by a newer harness — upgrade the harness to open it"
              id version +session-format-version+)
      (format nil "session \"~a\" uses log format v~d, older than the supported v~d, and this build ships no upgrade path for it"
              id version +session-format-version+)))
