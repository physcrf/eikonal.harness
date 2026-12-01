;;;; spec.lisp --- the `session_projcache' domain declaration and its record schemas
;;;;
;;;; Port of `session-projection-cache/src/spec.ts'.  The spec is the single
;;;; source of the domain's identity, version, layout, and record schema; the
;;;; storage-domain routing decides the medium.  One record per session holds the
;;;; full projection checkpoint for that session, and the whole record is replaced
;;;; on every write.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Record schemas are schemastery, not zod
;;;;     `spec.ts' uses `z.object', `z.record', and `z.json'.  This port has one
;;;;     validation library, so the row, identity, and record schemas are
;;;;     schemastery, exactly as `eikonal.harness.storage.storage-domain' declares its own.
;;;;   The `z.json()' row value is SCHEMA-ANY
;;;;     The unit contract already requires plain JSON, and both durable paths
;;;;     fence it: CHECKPOINT snapshots the state through SNAPSHOT-JSON-VALUE, and
;;;;     the domain writer spells the record with the JSON writer.  A schema for
;;;;     "any JSON" would be a second spelling of the same rule, so the row value
;;;;     admits anything and the snapshot is what enforces the contract.
;;;;   The empty rows object is stated in the schema
;;;;     A record with no persisted unit writes `+EMPTY-OBJECT+' for its rows, and
;;;;     SCHEMA-DICT refuses that sentinel, so the rows schema is the union of the
;;;;     keyed table and the empty object.
;;;;   The spelling is this port's
;;;;     `formatVersion', `createdAt', and the rest are the original's wire
;;;;     spelling.  This port's durable spelling is kebab-case keywords (log.md
;;;;     §3.3), so the stored documents carry `format-version' and `created-at'
;;;;     and a reader of the port's own cache round-trips them.  The archived
;;;;     upstream fixtures under the package's `tests/fixtures' are therefore not
;;;;     byte-readable here; see the suite header.

(in-package #:eikonal.harness.session.session-projection-cache)

;;; ---------------------------------------------------------------------------
;;; The domain's identity
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +projection-cache-domain-name+ "session_projcache"
  :test #'equalp
  :documentation "The domain name every record of this cache lives under.")

(defconstant +projection-cache-domain-version+ 7
  "The cache record generation this build writes.")

(alexandria:define-constant +projection-cache-compatible-versions+ '(3 4 5 6)
  :test #'equalp
  :documentation "Predecessor generations whose records stay structurally readable.

They are read-compatible only: a record admitted here still has to pass the
per-row version guard and the lifecycle identity match before it can shortcut a
fold, and a missing Session format generation never matches.")

;;; ---------------------------------------------------------------------------
;;; The record schemas
;;; ---------------------------------------------------------------------------

(defun %seq-cursor-schema ()
  "A schema accepting a cursor of -1 or a non-negative event sequence number."
  (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) -1))

(defparameter +checkpoint-row-schema+
  (schemastery:schema-object
   (list :ver (schemastery:schema-natural)
         :seq (%seq-cursor-schema)
         :val (schemastery:schema-any)))
  "One persisted checkpoint row: the unit's state version, the sequence number it
was folded at (-1 is the before-first-event cursor), and the plain-JSON state.

A row is never wrong, only possibly stale: the sequence number says exactly how
stale, and a version mismatch against the live unit discards it at read time.")

(defparameter +checkpoint-identity-schema+
  (schemastery:schema-object
   (list :format-version (schemastery:schema-natural)
         :created-at (schemastery:schema-natural)
         :cwd (schemastery:schema-string)
         :is-seeded (schemastery:schema-boolean)
         :inherited-event-count (schemastery:schema-natural)))
  "The immutable header fields a stored record is bound to.

A session id names a slot, not a lifecycle, so a record folded from a deleted and
recreated id, or from a log under a swapped persistence root, must not seed state
folded from an unrelated log.  The format and lineage fields are optional because
records admitted through the compatible versions predate them; the reader
interprets an absent lineage as unseeded only once the format generation matches.

`created-at' is declared here without `SCHEMA-REQUIRED', which the original's
`zod' object marks it with: a stored document's keys are strings, and a required
member is checked by its declared keyword name, which a string-keyed object never
states.  The reader enforces it instead — an absent creation time cannot equal the
live header's, so the record is refused rather than seeding anything.")

(defparameter +checkpoint-record-schema+
  (schemastery:schema-object
   (list :identity +checkpoint-identity-schema+
         :rows (schemastery:schema-union
                (list (schemastery:schema-dict +checkpoint-row-schema+
                                               (schemastery:schema-string))
                      (schemastery:schema-const +empty-object+)))))
  "One session's stored record: the log identity it was folded from plus its
checkpoint rows keyed by projection key.

The whole record is replaced on every write, because the registry checkpoint is
always the complete per-session cut.")

;;; ---------------------------------------------------------------------------
;;; The domain spec
;;; ---------------------------------------------------------------------------

(defparameter +projection-cache-domain-spec+
  (domain-define
   (list :name +projection-cache-domain-name+
         :version +projection-cache-domain-version+
         :compatible-versions +projection-cache-compatible-versions+
         :invalid-records :backup-and-skip
         :layout :per-record
         :tables (list "sessions" (make-domain-table +checkpoint-record-schema+))))
  "The `session_projcache' domain.

The `per-record' layout scopes a version bump per session: after a bump a stale
session document is discarded on open while the rest of the domain stays usable,
instead of rejecting the whole medium.  `:backup-and-skip' makes a record that
still fails the schema disposable derived data — the domain layer moves the
document aside, logs the concrete failure, and serves the session as uncached,
so a malformed cache can never cost the boot.")
