;;;; catalog.lisp --- the parent-owned direct-child catalog and its fold
;;;;
;;;; Port of `packages/subagent/subagent/src/catalog.ts'.
;;;;
;;;; A parent Session is the durable record of its direct children: every
;;;; successful creation appends one `subagent/catalog' fact, and the projection
;;;; folds those facts into the current rows.  A fork seed's ancestor facts are
;;;; excluded by sequence, so a child's catalog starts empty.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The event payload omits `label' rather than carrying `undefined'
;;;;     A plist has no absent key with a value, so this port writes the member
;;;;     only when the descriptor stated one — the same conditional spread the
;;;;     original uses — and reads it back with MEMBER for presence, never with
;;;;     a truth test, because an empty-string label is a label.
;;;;   The state's `head' is a chunked-list plist, or NIL when empty
;;;;     `ChunkedList | undefined' is `EIKONAL.HARNESS.UTIL.CHUNKED-LIST''s node plist, or
;;;;     NIL for an empty chain, exactly as that module's own head is.
;;;;   The schemas are SCHEMASTERY schemas
;;;;     The original's zod `eventDataSchema' and `stateSchema' are SCHEMASTERY
;;;;     schemas here, called as `(funcall schema value)'; the payload schema is
;;;;     handed to CHUNKED-LIST-SCHEMA so the fold's own persisted chain is
;;;;     validated on restore.
;;;;   The wire-view schema is permissive
;;;;     The original validated the served row array with zod; the rows this
;;;;     fold serves have already survived the fold, so the port states
;;;;     SCHEMA-ANY rather than re-spelling the same union.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The payload
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-catalog-version+ 0
  :test #'equalp
  :documentation "Current payload version for `subagent/catalog' events.")

(defun %catalog-inner-schema (mode label-required-p)
  "The payload schema for one MODE's fact, as the original's discriminated arm.

Every member the original's arm states without `?` is marked required, because an
object schema in this port accepts an omitted member unless the member's own
schema says otherwise."
  (flet ((required (schema) (schemastery:schema-required schema)))
    (schemastery:schema-object
     (list :version (required (schemastery:schema-const +subagent-catalog-version+))
           :child-id (required (schemastery:schema-string))
           :child-created-at (required (schemastery:schema-natural))
           :mode (required (schemastery:schema-const mode))
           :label (if label-required-p
                      (required (schemastery:schema-string))
                      (schemastery:schema-string))))))

(defparameter +subagent-catalog-event-data-schema+
  (schemastery:schema-union (list (%catalog-inner-schema :one-shot nil)
                                  (%catalog-inner-schema :continuable t)))
  "One complete parent-owned catalog fact.

The original's schema is a discriminated union: a `one-shot' fact may omit its
label and a `continuable' fact must state one.  The port states the same two arms
as a union, so a continuable fact without a label is refused here as it is there,
while a one-shot fact still omits the member it has no value for.")

(defun %catalog-event-data (descriptor child)
  "The durable payload for DESCRIPTOR establishing CHILD.

DESCRIPTOR carries `:MODE' and, when the child has one, `:LABEL'."
  (list* :version +subagent-catalog-version+
         :child-id (session-header-id child)
         :child-created-at (session-header-created-at child)
         :mode (getf descriptor :mode)
         (when (member :label descriptor) (list :label (getf descriptor :label)))))

;;; ---------------------------------------------------------------------------
;;; The fold
;;; ---------------------------------------------------------------------------

(defparameter +subagent-catalog-state-schema+
  (schemastery:schema-object
   ;; Required, as the original's `.strict()' state schema has it: SCHEMASTERY
   ;; drops a declared member the data does not hold, so without this a persisted
   ;; row missing the cut would be accepted here and then compare against NIL.
   (list :inherited-event-count (schemastery:schema-required
                                 (schemastery:schema-natural))
         :head (schemastery:schema-union
                (list (schemastery:schema-const nil)
                      (chunked-list-schema +subagent-catalog-event-data-schema+)))))
  "The parent catalog fold state: the inherited prefix length and the head chain.")

(defun make-catalog-state (&key inherited-event-count head)
  "Build one parent catalog fold state."
  (list :inherited-event-count inherited-event-count :head head))

(defun %catalog-apply (state event)
  "The catalog fold's transition for one committed EVENT.

A fact from the fork-inherited prefix is not this parent's own child and is
skipped; every own fact appends to the chunked chain."
  (if (or (not (eq (event-type event) :subagent/catalog))
          (< (event-seq event) (getf state :inherited-event-count)))
      state
      (make-catalog-state
       :inherited-event-count (getf state :inherited-event-count)
       :head (append-chunked-list (getf state :head)
                                  (funcall +subagent-catalog-event-data-schema+
                                           (event-data event))))))

(defun %subagent-catalog-entries (state)
  "STATE's current direct-child rows, in parent catalog event order."
  (let ((entries (make-array 0 :adjustable t :fill-pointer 0)))
    (iterate-chunked-list
     (getf state :head)
     (lambda (data)
       (vector-push-extend
        (list* :id (getf data :child-id)
               :created-at (getf data :child-created-at)
               :mode (getf data :mode)
               (when (member :label data) (list :label (getf data :label))))
        entries)))
    (coerce entries 'vector)))

(defparameter subagent-catalog-projection-definition
  (make-projection-definition
   :key "subagentCatalog"
   :state-schema +subagent-catalog-state-schema+
   :init (lambda (header inherited-event-count)
           (declare (ignore header))
           (make-catalog-state :inherited-event-count inherited-event-count :head nil))
   :apply #'%catalog-apply
   :wire-view-schema (schemastery:schema-any)
   :wire-view #'%subagent-catalog-entries
   :state-version 2)
  "The parent-owned direct-child catalog projection unit.")

;;; ---------------------------------------------------------------------------
;;; Establishing one child
;;; ---------------------------------------------------------------------------

(defun establish-catalog-child (parent child descriptor)
  "Append a complete direct-child discovery fact to PARENT.

CHILD is the established child's immutable session header and DESCRIPTOR the
mode-discriminated creation label frozen with it."
  (session-append parent :subagent/catalog (%catalog-event-data descriptor child)))
