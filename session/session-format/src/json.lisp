;;;; json.lisp --- the durable boundary's value checks
;;;;
;;;; Port of packages/session/session-format/src/json.ts.
;;;;
;;;; Everything a physical codec or a restorer hands across the durable boundary
;;;; is checked here first: a value that survives a JSON round trip, an integer a
;;;; JavaScript reader represents exactly, and a header whose scalars a resume
;;;; can key off.  The original leans on `dsh-util-values' for the value walk and
;;;; on JavaScript's own number model for the rest.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `-0' is not refused
;;;;     `Object.is(value, -0)' exists because JSON.stringify(-0) is "0", so the
;;;;     sign is lost on the way out.  The literal -0 is the integer zero here
;;;;     and the float -0.0 is not an integer at all, so the case cannot arise
;;;;     and the check is not ported — the same reasoning
;;;;     EIKONAL.HARNESS.CORE.SESSION's TYPES.LISP records for its own brand constructors.
;;;;   An object is EIKONAL.HARNESS.UTIL.JSON's judgement
;;;;     `typeof value === 'object' && value !== null && !Array.isArray(value)'
;;;;     is what a JavaScript object is.  Here it is JSON-OBJECT-P, which is the
;;;;     one test this port spells an object with, so the two readers can never
;;;;     disagree about what a header may be.
;;;;   A JSON boolean is T or NIL, and must be STATED
;;;;     `typeof x === 'boolean'' refuses null and absence alike; here that is
;;;;     `%STATED-BOOLEAN-P', which accepts only a stated T or NIL.  Reading the
;;;;     value alone would accept an absent field, because NIL is JSON false —
;;;;     the one place a value read and a stated read differ for this field.
;;;;     JSON null is the symbol `NULL' and is not a boolean, so it is refused.
;;;;   `undefined' is not a refusal reason
;;;;     `snapshotJsonValue(undefined)' answers undefined, which is how the
;;;;     original's snapshot refuses a value JSON cannot carry.  NIL is JSON
;;;;     false here and is lossless, so the second value
;;;;     SNAPSHOT-JSON-VALUE answers is the whole test.

(in-package #:eikonal.harness.session.session-format)

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.

Defined here as well as in EIKONAL.HARNESS.CORE.SESSION because the original's package has no
dependency on `dsh-session' and this port keeps that boundary: a version, a
count, and a timestamp are what crosses it, and a value above this bound would
arrive rounded on the other side.")

;;; ---------------------------------------------------------------------------
;;; The scalar checks
;;; ---------------------------------------------------------------------------

(defun %stated-boolean-p (record key)
  "Whether RECORD states KEY with a JSON boolean value.

A JSON boolean is T or NIL, and NIL is also what an absent member reads as, so a
value read cannot tell a stated false from a missing key.  The walk answers
presence and value together, which is what the original's `typeof … ===
\"boolean\"' asks of an indexed read."
  (loop for (candidate value) on record by #'cddr
        when (eql candidate key)
          return (or (eq value t) (null value))
        finally (return nil)))

(defun is-session-format-json-object (value)
  "Whether VALUE is a JSON object, which is what a header must be.

Kept under the original's name because it is part of this package's exported
surface; the judgement itself is EIKONAL.HARNESS.UTIL.JSON's, so a header this module
accepts is one the JSON reader can carry too."
  (json-object-p value))

(defun %integer-value-p (value)
  "Whether VALUE is a JSON integer: an exact integer or an integral float.

The original tests `Number.isSafeInteger', which accepts a value that arrived as
JSON `5.0'; the durable reader keeps such a value a double, so a check that
insisted on INTEGERP would refuse a log the original accepts."
  (or (integerp value)
      (and (floatp value) (= value (fround value)))))

(defun session-format-count (value label)
  "Admit VALUE as a count, which must be a non-negative safe integer.

LABEL names the subject in the refusal, the way the original's template literals
do.  See the file header for the negative zero the original also refuses."
  (unless (and (%integer-value-p value) (<= 0 value +max-safe-integer+))
    (error 'session-format-error
           :message (format nil "~a must be a non-negative safe integer" label)))
  value)

(defun session-format-safe-integer (value label)
  "Admit VALUE as a safe integer, which may be negative.

Same admission as SESSION-FORMAT-COUNT without the sign restriction.  The
original keeps the two apart because a count is a length and an integer may be
an offset; the message differs by the word `non-negative'."
  (unless (and (%integer-value-p value) (<= (- +max-safe-integer+) value +max-safe-integer+))
    (error 'session-format-error
           :message (format nil "~a must be a safe integer" label)))
  value)

(defun session-format-version (value &optional (label "Session format version"))
  "Admit VALUE as a non-negative integral format version.

A version is a count with its own default label, because every call site but the
chain's names the version it is validating."
  (session-format-count value label))

(defun inspect-session-format-version (header-value)
  "Read only the version required for directional dispatch.

Refuses a value that is not an object before reading the version, so a caller
that dispatches on this gets the object complaint rather than a missing-slot one."
  (unless (is-session-format-json-object header-value)
    (error 'session-format-error :message "Session header must be a JSON object"))
  (session-format-version (getf header-value :version)))

;;; ---------------------------------------------------------------------------
;;; The detached snapshots
;;; ---------------------------------------------------------------------------

(defun snapshot-session-format-json (value &optional (label "Session value"))
  "Detach VALUE as lossless JSON, and answer the copy.

The copy shares no structure with VALUE, so a later write to the caller's value
cannot reach it.  A value with no JSON spelling is refused rather than flattened;
see EIKONAL.HARNESS.UTIL.VALUES for what has none.  The original also freezes the copy, which
DEEP-FREEZE records as an intent here rather than an act."
  (multiple-value-bind (snapshot present) (snapshot-json-value value)
    (unless present
      (error 'session-format-error
             :message (format nil "~a is not lossless JSON" label)))
    (deep-freeze snapshot)))

(defun snapshot-session-format-header (header &optional (label "Session header"))
  "Snapshot one logical header without inspecting an event body.

The four scalars a resume keys off are checked here — the version, the id, the
creation time, and the fork lineage — because a header is read before any event
is decoded, so a malformed one has to be refused on its own.  Optional fields are
not checked: this boundary does not know which deployment wrote them."
  (let ((snapshot (snapshot-session-format-json header label)))
    (unless (is-session-format-json-object snapshot)
      (error 'session-format-error
             :message (format nil "~a must be a JSON object" label)))
    (inspect-session-format-version snapshot)
    (unless (stringp (getf snapshot :id))
      (error 'session-format-error
             :message (format nil "~a id must be a string" label)))
    (session-format-count (getf snapshot :created-at)
                          (format nil "~a createdAt" label))
    (unless (%stated-boolean-p snapshot :is-seeded)
      (error 'session-format-error
             :message (format nil "~a isSeeded must be a boolean" label)))
    (session-format-count (getf snapshot :delegation-depth)
                          (format nil "~a delegationDepth" label))
    snapshot))
