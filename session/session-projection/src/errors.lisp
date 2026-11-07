;;;; errors.lisp --- the refusals the projection registry authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; @deepseek-ai/dsh-session-projection's src/index.ts.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller
;;;; can match is the wording.  Each refusal gets a condition class here, the
;;;; collection the sibling modules already performed, and the reports reproduce
;;;; that wording exactly.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SESSION-PROJECTION-ERROR-CODE is
;;;;     the programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' for the reason the
;;;;     sibling modules' files give — the original's `errorInfo' tests
;;;;     `instanceof HarnessError', which a bare `Error' answers undefined and a
;;;;     `harness.error' subclass would answer with an `:info' upstream never wrote
;;;;     — and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     Every refusal names a value the caller needs — the key it was about, the
;;;;     state version that clashed, the sequence number the log lacked — so each
;;;;     puts those values in slots and computes the report from them, which is
;;;;     SESSION-PERSISTENCE's reading: one place a message can be wrong instead of
;;;;     two.  The values are computed at the call site; no report reaches for a
;;;;     helper defined in a later file.
;;;;   Two refusals that differ by a fixed word are not one class
;;;;     The restore-time and the drive-time gap checks say the same thing about the
;;;;     same two values — a key and the missing sequence number — and differ only
;;;;     in the verb, `restore' against `advance'.  That verb is the rule, not a
;;;;     value the caller supplied: one refuses a fold over a supplied log and the
;;;;     other a live cell's advance, so each keeps its own class, the same reading
;;;;     SETTINGS/SETTINGS took of its fixed-word pairs.

(in-package #:eikonal.harness.session.session-projection)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition session-projection-error (error)
  ((code :initarg :code :reader session-projection-error-code))
  (:documentation
   "Base for every refusal the projection registry authors itself.

CODE is the stable machine-readable tag — `:key-shape',
`:state-version-shape', `:view-pairing', `:key-version-conflict',
`:state-not-json', `:restore-row-unusable', `:restore-gap', `:advance-gap' — and
is what a caller routes on.  Every subclass reports the wording the original
threw, so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (session-projection-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Registering a unit
;;; ---------------------------------------------------------------------------

(define-condition projection-key-shape-error (session-projection-error)
  ((key :initarg :key :reader projection-key-shape-error-key))
  (:default-initargs :code :key-shape)
  (:documentation
   "A unit was registered under a key that is not a non-empty string.

KEY is the offending value.  The key is the object key a served value and a
checkpoint row carry, on the wire and in the durable cache, so it has to be a
string rather than a keyword or a symbol.")
  (:report (lambda (condition stream)
             (format stream "session projection key must be a non-empty string, got ~s"
                     (projection-key-shape-error-key condition)))))

(define-condition projection-state-version-shape-error (session-projection-error)
  ((key :initarg :key :reader projection-state-version-shape-error-key)
   (state-version :initarg :state-version
                  :reader projection-state-version-shape-error-state-version))
  (:default-initargs :code :state-version-shape)
  (:documentation
   "A unit stated a STATE-VERSION that is not a non-negative integer.

KEY is the unit's key and STATE-VERSION the value it stated.  The version is the
persisted-cache invalidation key, so a float or a negative number cannot be
compared for equality against a stored row.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s stateVersion must be a non-negative integer, got ~s"
                     (projection-state-version-shape-error-key condition)
                     (projection-state-version-shape-error-state-version condition)))))

(define-condition projection-view-pairing-error (session-projection-error)
  ((key :initarg :key :reader projection-view-pairing-error-key))
  (:default-initargs :code :view-pairing)
  (:documentation
   "A unit stated a client view without its schema, or a schema without its view.

KEY is the unit's key.  The two travel together or not at all: a unit that states
neither is host-only and is omitted from client snapshots, and neither half alone
can serve a view.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s must state a wire view and its schema together, or neither"
                     (projection-view-pairing-error-key condition)))))

(define-condition projection-key-version-conflict-error (session-projection-error)
  ((key :initarg :key :reader projection-key-version-conflict-error-key)
   (existing-state-version :initarg :existing-state-version
                           :reader projection-key-version-conflict-error-existing-state-version)
   (state-version :initarg :state-version
                  :reader projection-key-version-conflict-error-state-version))
  (:default-initargs :code :key-version-conflict)
  (:documentation
   "A key already registered at one STATE-VERSION was registered again at another.

KEY is the shared key, EXISTING-STATE-VERSION the version the live registration
carries and STATE-VERSION the version the new one states.  Registrants sharing a
key share one unit, so a version disagreement means the two cached state shapes
differ and the cells cannot be shared — the one incompatibility a runtime
comparison can name, since everything else about a definition is functions.")
  (:report (lambda (condition stream)
             (format stream "session projection key ~s is already registered at stateVersion ~d; refusing to share it with stateVersion ~d"
                     (projection-key-version-conflict-error-key condition)
                     (projection-key-version-conflict-error-existing-state-version condition)
                     (projection-key-version-conflict-error-state-version condition)))))

;;; ---------------------------------------------------------------------------
;;; Checkpointing and the watermark
;;; ---------------------------------------------------------------------------

(define-condition projection-state-not-json-error (session-projection-error)
  ((key :initarg :key :reader projection-state-not-json-error-key))
  (:default-initargs :code :state-not-json)
  (:documentation
   "A unit's state is not lossless JSON, so it cannot be checkpointed.

KEY is the unit's key.  The durable projection cache is JSON, and the detaching
copy such a state would otherwise produce is null, which would enter the cache as
a silently wrong value.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s state is not lossless JSON and cannot be checkpointed"
                     (projection-state-not-json-error-key condition)))))

(define-condition projection-restore-row-unusable-error (session-projection-error)
  ((key :initarg :key :reader projection-restore-row-unusable-error-key)
   (base-seq :initarg :base-seq :reader projection-restore-row-unusable-error-base-seq))
  (:default-initargs :code :restore-row-unusable)
  (:documentation
   "A restore was asked to resume from a CHECKPOINT row it cannot use.

KEY is the unit's key and BASE-SEQ the sequence number the caller asked to resume
from.  The row is unusable because it is absent, its :VER does not match the live
unit's version, or its :SEQ lies beyond the supplied log end.  Refused rather
than refolded silently, because a caller that asked for a cut must learn the cut
is not available.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s cannot restore from seq ~d: its checkpoint row is missing, version-mismatched, or beyond the supplied log end; re-read from seq 0"
                     (projection-restore-row-unusable-error-key condition)
                     (projection-restore-row-unusable-error-base-seq condition)))))

(define-condition projection-restore-gap-error (session-projection-error)
  ((key :initarg :key :reader projection-restore-gap-error-key)
   (seq :initarg :seq :reader projection-restore-gap-error-seq))
  (:default-initargs :code :restore-gap)
  (:documentation
   "A restore's tail read does not carry the sequence number it is folding.

KEY is the unit's key and SEQ the sequence number the supplied log lacks.  The
restore folds a contiguous tail, so a gap means the supplied events are not the
log the checkpoint was taken over and the fold cannot proceed.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s cannot restore across missing seq ~d"
                     (projection-restore-gap-error-key condition)
                     (projection-restore-gap-error-seq condition)))))

(define-condition projection-advance-gap-error (session-projection-error)
  ((key :initarg :key :reader projection-advance-gap-error-key)
   (seq :initarg :seq :reader projection-advance-gap-error-seq))
  (:default-initargs :code :advance-gap)
  (:documentation
   "A live cell cannot advance across a sequence number its session lacks.

KEY is the unit's key and SEQ the missing sequence number.  A live session's log
is always contiguous, so this is a detached session built from a log with a hole;
the drive refuses rather than fold an event out of order.")
  (:report (lambda (condition stream)
             (format stream "session projection ~s cannot advance across missing seq ~d"
                     (projection-advance-gap-error-key condition)
                     (projection-advance-gap-error-seq condition)))))
