;;;; store.lisp --- insertion-ordered entry tables and scoped layer ownership
;;;;
;;;; Port of packages/core/scope/src/store.ts.
;;;;
;;;; Differences from the original:
;;;;
;;;; * The original hands out live iterators, and draining a table detaches
;;;;   them from later insertions.  A Common Lisp reader answers a detached
;;;;   alist instead, so a reader is a snapshot: one taken before a drain is
;;;;   already detached, and one taken before a later insertion does not see
;;;;   it.  An insertion's undo removes the exact entry it made, by identity.
;;;; * `ScopedLayers.merge' answers an insertion-ordered alist rather than a
;;;;   Map, keeping the original's rule that a name already present keeps its
;;;;   position when a nearer scope shadows its value.
;;;; * EFFECT reproduces the original's rollback when the change notification
;;;;   throws: the mutation is undone, the notification runs a second time, and
;;;;   the failure propagates.  The generator is driven by hand here because
;;;;   FIBER-EFFECT does not drain a disposer its EXECUTE never returned.
;;;; * Names are compared with EQUAL, so a caller may spell them as strings the
;;;;   way the original does or as the symbols a Common Lisp caller reaches for.

(in-package #:eikonal.harness.core.scope)

;;; ---------------------------------------------------------------------------
;;; Named entries
;;; ---------------------------------------------------------------------------

(defstruct (named-entries (:constructor make-named-entries (duplicate-error)))
  "Insertion-ordered named entries with caller-owned duplicate diagnostics.

DUPLICATE-ERROR is called with the offending name and must answer a condition to
signal.  Values are borrowed.  Each successful insertion answers an idempotent
undo that removes exactly that insertion."
  (duplicate-error nil)
  (pairs '()))

(defun named-entries-insert (entries name value)
  "Insert VALUE under NAME, answering an idempotent undo for this insertion.

The undo is inactive once it has run, so calling it after the name has been
inserted again does not remove the newer entry."
  (when (named-entries-has entries name)
    (error (funcall (named-entries-duplicate-error entries) name)))
  (let ((cell (cons name value)))
    (setf (named-entries-pairs entries)
          (append (named-entries-pairs entries) (list cell)))
    (let ((active t))
      (lambda ()
        (when active
          (setf active nil)
          (setf (named-entries-pairs entries)
                (remove cell (named-entries-pairs entries) :test #'eq)))
        nil))))

(defun named-entries-get (entries name)
  "The value retained under NAME, or NIL when absent."
  (let ((cell (assoc name (named-entries-pairs entries) :test #'equal)))
    (and cell (cdr cell))))

(defun named-entries-has (entries name)
  "Return T when NAME is present."
  (and (assoc name (named-entries-pairs entries) :test #'equal) t))

(defun named-entries-keys (entries)
  "The live names in insertion order, as a detached list."
  (mapcar #'car (named-entries-pairs entries)))

(defun named-entries-entries (entries)
  "The live entries in insertion order, as a detached alist.

Fresh conses, so a caller may shadow a value in place without writing to this
table — which is what SCOPED-LAYERS-MERGE does."
  (mapcar (lambda (cell) (cons (car cell) (cdr cell)))
          (named-entries-pairs entries)))

(defun named-entries-values (entries)
  "The live values in insertion order, as a detached list."
  (mapcar #'cdr (named-entries-pairs entries)))

(defun named-entries-empty-p (entries)
  "Return T when this table has no entries."
  (null (named-entries-pairs entries)))

;;; ---------------------------------------------------------------------------
;;; Anonymous entries
;;; ---------------------------------------------------------------------------

(defstruct (anonymous-entries (:constructor make-anonymous-entries ()))
  "Insertion-ordered anonymous entries with independent registration identity.

Equal values remain separate registrations.  Values are borrowed.  Each append
answers an idempotent undo that removes exactly that append."
  (cells '()))

(defun anonymous-entries-append (entries value)
  "Append VALUE as an independently owned registration, answering its undo."
  (let ((cell (list value)))
    (push cell (anonymous-entries-cells entries))
    (let ((active t))
      (lambda ()
        (when active
          (setf active nil)
          (setf (anonymous-entries-cells entries)
                (remove cell (anonymous-entries-cells entries) :test #'eq)))
        nil))))

(defun anonymous-entries-values (entries)
  "The live values in insertion order, as a detached list."
  (mapcar #'car (reverse (anonymous-entries-cells entries))))

(defun anonymous-entries-empty-p (entries)
  "Return T when this table has no entries."
  (null (anonymous-entries-cells entries)))

;;; ---------------------------------------------------------------------------
;;; Scoped layers
;;; ---------------------------------------------------------------------------

(defgeneric layer-empty-p (layer)
  (:documentation
   "Return T when every table in LAYER is empty.

LAYER is the aggregate one scope contributes to a registry, so a registry
defines what its own layers hold and therefore when one can be reclaimed.  Both
entry tables satisfy the protocol, as the original's `ScopeLayer' interface lets
them, since each knows its own emptiness.")
  (:method ((layer named-entries))
    (named-entries-empty-p layer))
  (:method ((layer anonymous-entries))
    (anonymous-entries-empty-p layer)))

(defstruct (scoped-layers (:constructor %make-scoped-layers (create-layer on-change)))
  "The global and exact-scope layers of one registry.

CREATE-LAYER builds an aggregate layer for a scope key, or for NIL meaning the
context-global one, and ON-CHANGE reports that a layer's contents moved."
  (create-layer nil)
  (on-change nil)
  (global nil)
  (scoped (make-hash-table :test 'eq)))

(defun make-scoped-layers (create-layer on-change)
  "Create the layer store, building the context-global layer eagerly."
  (let ((layers (%make-scoped-layers create-layer on-change)))
    (setf (scoped-layers-global layers) (funcall create-layer nil))
    layers))

(defun scoped-layers-peek (layers scope)
  "The existing exact-scope overlay for SCOPE, or NIL without creating one.

Deliberately chain-blind: a caller addressing one scope's OWN contributions —
its restrictions, its guards — must not silently pick up an ancestor's.  Use
SCOPED-LAYERS-CHAIN-LAYERS where inheritance is the point."
  (and scope (gethash scope (scoped-layers-scoped layers))))

(defun scoped-layers-chain-layers (layers scope)
  "Existing overlays along SCOPE's parent chain, farthest ancestor first.

The exact scope comes last, so a caller layering them in order gives the nearest
scope the final word.  Absent overlays are skipped."
  (let ((found '()))
    (dolist (key (reverse (scope-chain-of scope)) (nreverse found))
      (let ((layer (gethash key (scoped-layers-scoped layers))))
        (when layer (push layer found))))))

(defun scoped-layers-merge (layers scope pick)
  "Materialize global named entries followed by scope-chain shadows.

PICK selects the named table from a layer.  The answer is an insertion-ordered
alist with the nearest scope's value winning a name, while a name already
present keeps the position it was first seen at."
  (let ((merged (named-entries-entries
                 (funcall pick (scoped-layers-global layers))))
        (extra '()))
    (dolist (layer (scoped-layers-chain-layers layers scope))
      (dolist (cell (named-entries-entries (funcall pick layer)))
        ;; Both lists are consulted, so a name a later layer repeats keeps the
        ;; position it was first seen at, as it did while new names were appended
        ;; onto the growing MERGED and the next lookup found them there.
        (let ((existing (or (assoc (car cell) merged :test #'equal)
                            (assoc (car cell) extra :test #'equal))))
          (if existing
              (setf (cdr existing) (cdr cell))
              ;; PREPENDED and reversed at the end, so the spine is consed once
              ;; per new name rather than copied once per new name.
              (push (cons (car cell) (cdr cell)) extra)))))
    (nconc merged (nreverse extra))))

(defun scoped-layers-effect (layers ctx action &key (label "anonymous") (notify t))
  "Attach one synchronous layer mutation to its registration context.

CTX determines both scope visibility and effect ownership: the mutation lands in
the layer for CTX's scope, or the global layer when it has none, and is released
with CTX's fiber.  ACTION receives that layer and returns its synchronous undo.
NOTIFY controls whether the change is reported, at registration and again at
disposal.

Answers the exact disposer CONTEXT-EFFECT returned, so an owner can nest it in
an ordered composite effect.  A change notification that throws rolls the
mutation back and reports the rollback before the failure propagates."
  (let ((scope (scope-of ctx)))
    (%context-effect*
     ctx
     (lambda ()
       (let (layer
             (created nil))
         (if (null scope)
             (setf layer (scoped-layers-global layers))
             (let ((existing (gethash scope (scoped-layers-scoped layers))))
               (if existing
                   (setf layer existing)
                   (progn
                     (setf layer (funcall (scoped-layers-create-layer layers) scope))
                     (setf (gethash scope (scoped-layers-scoped layers)) layer)
                     (setf created t)))))
         (let ((undo (handler-case (funcall action layer)
                       (error (condition)
                         ;; A failed mutation that left nothing behind must not
                         ;; leave its layer behind either.
                         (when (and created (layer-empty-p layer))
                           (remhash scope (scoped-layers-scoped layers)))
                         (error condition)))))
           (let ((disposer
                   (lambda ()
                     (funcall undo)
                     (when (and scope (layer-empty-p layer))
                       (remhash scope (scoped-layers-scoped layers)))
                     (when notify (funcall (scoped-layers-on-change layers)))
                     nil)))
             (when notify
               (handler-case (funcall (scoped-layers-on-change layers))
                 (error (condition)
                   ;; The registration failed, so the mutation it just made is
                   ;; undone and the notification that rollback owes is
                   ;; reported, in that order, before the failure propagates.
                   (funcall disposer)
                   (error condition))))
             disposer))))
     label)))
