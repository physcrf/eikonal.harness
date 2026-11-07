;;;; events.lisp --- the change event one durable write emits
;;;;
;;;; Port of packages/storage/storage-domain/src/events.ts.
;;;;
;;;; Every durable write emits one `domain/changed' after the backend has
;;;; acknowledged durability, carrying the new snapshot and an operation
;;;; discriminant — never the old value, so a consumer that needs a diff keeps
;;;; its own previous snapshot.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The payload is a plist
;;;;     `DomainChanged' is a closed union of two object shapes.  The port spells
;;;;     it as one plist whose `:operation' member is the discriminant:
;;;;       (:domain D :table T :key K :operation :put :value V)
;;;;       (:domain D :table T :key K :operation :deleted)
;;;;     `:operation' is a keyword where the original's is the string `'put'' or
;;;;     `'deleted''; a discriminant of a closed vocabulary is a keyword here.
;;;;   A `put' of a JSON false keeps its `:value'
;;;;     The deleted shape carries no value at all.  A `put' whose value is NIL
;;;;     — JSON false — would be indistinguishable from that by GETF alone, so
;;;;     the reader asks whether the key is stated; MAKE-DOMAIN-CHANGED is what
;;;;     states it, and DOMAIN-CHANGED-VALUE answers NIL for both an absent
;;;;     member and a false one, exactly as the original's `change.value' does
;;;;     for `undefined' and `false'.
;;;;   `global' writes are marked by empty strings
;;;;     `table' and `key' are `''` for a global-singleton write, which the
;;;;     original states and the port keeps: the marker is a wire fact a consumer
;;;;     switches on, not an absence to infer.
;;;;   No `Events' declaration merging
;;;;     The original augments `@deepseek-ai/cordis''s `Events' interface with
;;;;     the `domain/changed' signature.  Cordis declares no such interface here;
;;;;     the event name and payload shape are what this file documents.

(in-package #:eikonal.harness.storage.storage-domain)

;;; ---------------------------------------------------------------------------
;;; The event name
;;; ---------------------------------------------------------------------------

(defconstant +domain-changed-event+ 'domain/changed
  "The event one durable domain write emits, as a context event key.

The original spells it `'domain/changed''.  A slashed name is a symbol here, and
the events service interns it to its own keyword, so a caller that writes the
string reaches the same listeners.")

;;; ---------------------------------------------------------------------------
;;; The payload
;;; ---------------------------------------------------------------------------

(defun make-domain-changed (domain table key operation &optional (value nil value-p))
  "Build one change payload.

OPERATION is `:put' or `:deleted'.  VALUE is stated only for a `:put' — the
supplied-p flag is what lets a `put' of JSON false keep its member, which a NIL
test could not tell from a deleted change.  TABLE and KEY are the empty string
for a global-singleton write."
  (list* :domain domain
         :table table
         :key key
         :operation operation
         (when value-p (list :value value))))

(defun domain-changed-domain (change)
  "The name of the domain CHANGE came from."
  (getf change :domain))

(defun domain-changed-table (change)
  "The table CHANGE was written to, or the empty string for a global write."
  (getf change :table))

(defun domain-changed-key (change)
  "The record key CHANGE was written under, or the empty string for a global write."
  (getf change :key))

(defun domain-changed-operation (change)
  "CHANGE's discriminant, `:PUT' or `:DELETED'."
  (getf change :operation))

(defun domain-changed-value (change)
  "CHANGE's new snapshot, or NIL when it carries none.

A `:deleted' change never carries one; a `:put' of JSON false carries one whose
value is NIL, so this reader alone cannot tell those two apart and a caller that
must does so with its own MEMBER test on `:value'."
  (getf change :value))
