;;;; backend.lisp --- the backend-facing vocabulary of the storage hub
;;;;
;;;; Port of packages/storage/storage/src/backend.ts.
;;;;
;;;; A backend owns exactly one medium and shares one lifecycle across every
;;;; facet it serves.  This file is the normative contract text for backend
;;;; implementers: the KV facet and its units are the only facet this port has a
;;;; consumer for, so a backend that cannot serve key-value storage omits
;;;; BACKEND-KV and resolution fails loud instead.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An interface is a class plus generic functions
;;;;     `StorageBackend', `KvFacet', and `KvUnit' are TypeScript interfaces,
;;;;     which have no runtime presence: participation is a compile-time
;;;;     obligation there.  The port has one class per interface and one generic
;;;;     function per member, so a backend states its participation by
;;;;     subclassing and answers the calls it serves.
;;;;   A required member has no default method, an optional one answers NIL
;;;;     `kv?' and `backupRecord?' are the original's optional members, so they
;;;;     have base methods answering NIL — what the original's absent member
;;;;     reads as at every use site.  Every required member is a generic with no
;;;;     default method, so a backend that does not implement one is reported by
;;;;     NO-APPLICABLE-METHOD, which names the generic and the class it reached.
;;;;     That is this port's counterpart of a missing implementation, and it is
;;;;     the reading EIKONAL.HARNESS.SPILL.SPILL records for its one abstract member, except
;;;;     that one conditions of its own is not needed for a whole protocol.
;;;;   A descriptor is a plist
;;;;     `KvUnitDescriptor' is projected from its owner's spec, and this port
;;;;     spells a JSON object as a plist, so a descriptor reads
;;;;     `(:name "cache" :version 3 :tables #("alpha" "beta") :has-global t
;;;;      :layout :per-record :compatible-versions #(2))'.
;;;;     `layout' and `compatible-versions' are absent rather than defaulted in
;;;;     the accessors: the original's `??' default belongs to the backend that
;;;;     reads the descriptor, so absence is reported as absence and the reader
;;;;     resolves it.
;;;;   `UNIT_NAME_RE' is a predicate
;;;;     `^[a-z][a-z0-9_]*$' is UNIT-NAME-P rather than a compiled scanner.  The
;;;;     accepted language is unchanged, both endpoints are pinned by the test
;;;;     suite, and a package that reads one character class needs no regular
;;;;     expression engine for it.
;;;;   Every promise is synchronous
;;;;     `open', `loadAll', `putRecord', `deleteRecord', `backupRecord',
;;;;     `setGlobal' and `close' answer their value directly, so a caller does
;;;;     not await and a backend does not schedule.  This is the standing
;;;;     difference of the port; see log.md §4.4.

(in-package #:eikonal.harness.native.storage-protocol)

;;; ---------------------------------------------------------------------------
;;; The name every unit and table is declared under
;;; ---------------------------------------------------------------------------

(defun unit-name-p (name)
  "Whether NAME may be a unit or table name.

The original's `UNIT_NAME_RE' is `/^[a-z][a-z0-9_]*$/': a name is safe as a file
name and as an SQL identifier segment without escaping, which is why a backend
may use it as one.  NAME must be a string — a symbol is not a name a medium can
be given — and the empty string is not one."
  (and (stringp name)
       (plusp (length name))
       (char<= #\a (char name 0) #\z)
       (loop for index from 1 below (length name)
             for character = (char name index)
             always (or (char<= #\a character #\z)
                        (char<= #\0 character #\9)
                        (char= character #\_)))))

;;; ---------------------------------------------------------------------------
;;; The unit descriptor
;;; ---------------------------------------------------------------------------

(defun unit-descriptor-name (descriptor)
  "The unit NAME of DESCRIPTOR, a string that matches UNIT-NAME-P.

It is also the file-name or SQL-identifier segment a backend materializes the
unit under."
  (getf descriptor :name))

(defun unit-descriptor-version (descriptor)
  "The unit format VERSION of DESCRIPTOR, a non-negative integer.

A backend stamps it on the medium at first materialization; a write always stamps
this one, whatever version the medium carried before."
  (getf descriptor :version))

(defun unit-descriptor-tables (descriptor)
  "The table names DESCRIPTOR declares, as a vector of strings.

Each matches UNIT-NAME-P."
  (getf descriptor :tables))

(defun unit-descriptor-has-global (descriptor)
  "Whether DESCRIPTOR declares the unit's global singleton slot.

T and NIL, this port's JSON booleans.  A unit that does not declare it refuses a
call to UNIT-SET-GLOBAL."
  (getf descriptor :has-global))

(defun unit-descriptor-layout (descriptor)
  "The medium layout DESCRIPTOR asks for, `:SINGLE', `:PER-RECORD', or NIL.

NIL means the descriptor does not state a layout and the backend resolves it to
`:single', the original's default.  `:single' keeps the whole unit in one
document; `:per-record' keeps each record in its own document, so a unit whose
records are large or sparse never rewrites the rest on one write, and a version
stamp the medium does not accept discards only that record instead of rejecting
the whole unit.  A backend that serves only one layout accepts the other's units
as foreign documents."
  (getf descriptor :layout))

(defun unit-descriptor-compatible-versions (descriptor)
  "The older unit versions DESCRIPTOR lists as readable, a vector or NIL.

The declaring owner vouches for them, typically by declaring the fields old
records lack as optional.  Reads of a `:per-record' unit accept documents stamped
with any listed version, and the legacy whole-unit bootstrap accepts a legacy file
stamped with one; writes always stamp UNIT-DESCRIPTOR-VERSION.  A `:single'
layout's reads stay exact-version."
  (getf descriptor :compatible-versions))

;;; ---------------------------------------------------------------------------
;;; The backend and its facets
;;; ---------------------------------------------------------------------------

(defclass storage-backend ()
  ()
  (:documentation
   "One registered backend: exactly one medium, one lifecycle for all its facets.

Subclass it, implement BACKEND-KV when the medium can serve key-value storage, and
register an instance in the hub's registry.  The lifecycles are the backend's own:
BACKEND-CLOSE drains every open unit, and a registration's disposer does not call
it, because the plugin that owns the backend unregisters first and closes after.

A backend records its own refusals as STORAGE-ERROR subclasses, which is what the
codes `:version-mismatch', `:malformed-medium', and `:closed' exist for."))

(defgeneric backend-close (backend)
  (:documentation
   "Drain in-flight writes across all open units of BACKEND and release its medium.

Idempotent, and safe to call concurrently: repeated calls answer once teardown
finishes.  Nothing is left open afterwards."))

(defgeneric backend-kv (backend)
  (:documentation
   "The key-value facet BACKEND serves, or NIL when it serves none.

The original's optional member: a backend that cannot serve key-value storage
omits it and a consumer that needs one fails loud rather than silently degrading."))

(defmethod backend-kv ((backend storage-backend))
  "Report that BACKEND serves no key-value facet."
  (declare (ignore backend))
  nil)

(defclass kv-facet ()
  ()
  (:documentation
   "The key-value data shape over one backend's medium: whole-unit snapshots plus
per-record durable writes."))

(defgeneric kv-open-unit (facet descriptor)
  (:documentation
   "Open one unit of FACET, creating it when the medium holds no trace of it.

DESCRIPTOR is a unit descriptor.  Materialization may defer to the first write,
but UNIT-LOAD-ALL answers the empty shape immediately: every declared table with
no records, and the global singleton as JSON null.

Signals VERSION-MISMATCH-ERROR when the medium already carries a version other
than UNIT-DESCRIPTOR-VERSION, and MALFORMED-MEDIUM-ERROR when the medium cannot
be read as this unit.  Opening the same unit name twice without closing the first
is a caller bug: a backend refuses it."))

(defclass kv-unit ()
  ()
  (:documentation
   "One opened unit of a KV facet.  Values are opaque JSON to this layer: no
schema, no events, no domain meaning.

The unit does not serialize concurrent writes — write ordering is the caller's,
and the domain layer runs one write chain per unit.  What the unit guarantees is
that each single call is atomic on the medium and durable once it answers, so a
crash after the answer followed by a re-open observes the write.  Any call after
UNIT-CLOSE signals CLOSED-ERROR."))

(defgeneric unit-load-all (unit)
  (:documentation
   "Read UNIT's full current snapshot.

Answers `(:tables TABLES :global VALUE)'.  TABLES is a plist keyed by the
descriptor's table names, each value a plist of record key to record, so an
untouched table is the empty plist.  VALUE is the global singleton, or the symbol
`CL:NULL' when it was never written or the descriptor declares none."))

(defgeneric unit-put-record (unit table key value)
  (:documentation
   "Upsert one record of UNIT durably, replacing an existing key.

TABLE is a declared table name and VALUE is opaque JSON.  In the `:per-record'
layout KEY becomes a path segment and must match `[a-zA-Z0-9_-]+', which a
backend refuses when it does not; in the `:single' layout keys stay opaque."))

(defgeneric unit-delete-record (unit table key)
  (:documentation
   "Delete one record of UNIT durably.

Idempotent: a key the unit does not hold is a no-op rather than a refusal."))

(defgeneric unit-backup-record (unit table key)
  (:documentation
   "Move one record's stored document out of UNIT's readable set, keeping its bytes.

Answers the medium location the document was moved to, or NIL when this unit has
no per-record document to move — the `:single' layout, or a row store.  The
original's optional member, and the reason its callers keep a reject-loud path.

After the move a later UNIT-LOAD-ALL reads the key as missing and a later
UNIT-PUT-RECORD recreates it fresh."))

(defmethod unit-backup-record ((unit kv-unit) table key)
  "Report that UNIT cannot move a record's document out of its readable set."
  (declare (ignore unit table key))
  nil)

(defgeneric unit-set-global (unit value)
  (:documentation
   "Write UNIT's global singleton durably.

Only valid when the descriptor declared UNIT-DESCRIPTOR-HAS-GLOBAL; a unit that
did not refuses rather than writing a slot no reader would find."))

(defgeneric unit-close (unit)
  (:documentation
   "Drain UNIT's in-flight writes and release it.

Idempotent.  A call that reads or writes after it signals CLOSED-ERROR."))
