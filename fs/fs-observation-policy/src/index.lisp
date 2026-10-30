;;;; index.lisp --- the observed-state gate and its three decisions
;;;;
;;;; Port of @deepseek-ai/dsh-fs-observation-policy (src/index.ts).
;;;;
;;;; A weak owner/target map records every authoritative presence or absence
;;;; observation, the two intent waterfalls derive guards from that state, and
;;;; the provider performs the atomic freshness or no-clobber check.  Without
;;;; this plugin, tools retain the bare provider's unconditional mutation
;;;; behavior.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The weak map is a hash table
;;;;     `WeakMap<object, Map<string, FsObservation>>` becomes one hash table
;;;;     with `:weakness :key`, whose values are the per-owner tables.  A
;;;;     collected owner therefore frees its state, which is what the WeakMap was
;;;;     for; the inner table is an ordinary EQUAL table keyed by target key.
;;;;
;;;;   A throw escapes synchronously
;;;;     The original defers its two decisions through `Promise.resolve().then`,
;;;;     so a rejection travels as a rejected promise rather than a synchronous
;;;;     throw through the waterfall.  There is no promise here, so the
;;;;     waterfall's caller sees the condition directly; what a caller must catch
;;;;     is the same FS_NOT_OBSERVED or FS_NOT_FOUND either way.
;;;;
;;;;   The listeners take the continuation and ignore it
;;;;     Occupying the single decision slot means never calling `next`.  A Common
;;;;     Lisp waterfall hands each listener the continuation as its last argument,
;;;;     so the listeners accept it and deliberately do not call it; the first
;;;;     registered listener therefore wins, and a second decider registered later
;;;;     is never reached.  First-wins is by convention, not enforced, exactly as
;;;;     the original's comment says.
;;;;
;;;;   One gate per load, not one per context
;;;;     The original creates its state in `apply()`, so a reload starts clean.
;;;;     The plugin body does the same, and the effect it registers clears the
;;;;     state on disposal so the release is observable and immediate rather than
;;;;     waiting for the collected object.
;;;;
;;;;   The state lives in a class
;;;;     It is a mutable record several operations read and write, which is this
;;;;     port's rule for choosing a class over a plist.
;;;;
;;;;   An invariant companion is not ported
;;;;     `src/invariant.ts` belongs to `dsh-invariants`, which this port records
;;;;     as not ported, so there is nothing for it to declare.

(in-package #:eikonal.harness.fs.fs-observation-policy)

;;; ---------------------------------------------------------------------------
;;; The gate
;;; ---------------------------------------------------------------------------

(defclass observed-state-gate ()
  ((observed :initform (make-hash-table :weakness :key :test 'eq)
             :accessor gate-observed))
  (:documentation
   "Per-load observed-file state and the three decisions taken over it.

OBSERVED maps an owner to that owner's own table of target key to observation.
An entry's presence is the prior-observation record, and its :KIND keeps a
confirmed absence distinct from a target never seen."))

(defun make-observed-state-gate ()
  "A gate with no recorded observations."
  (make-instance 'observed-state-gate))

(defun gate-get (gate owner target-key)
  "The observation GATE records for OWNER and TARGET-KEY, or NIL when unseen."
  (let ((by-target (gethash owner (gate-observed gate))))
    (and by-target (gethash target-key by-target))))

(defun gate-set (gate owner target-key observation)
  "Record OBSERVATION for OWNER and TARGET-KEY."
  (let ((by-target (gethash owner (gate-observed gate))))
    (unless by-target
      (setf by-target (make-hash-table :test 'equal))
      (setf (gethash owner (gate-observed gate)) by-target))
    (setf (gethash target-key by-target) observation))
  observation)

(defun gate-clear (gate)
  "Drop every recorded observation.

Disposal runs this so a reloaded plugin starts clean: the weak table would be
collected anyway, but replacing it makes the release immediate."
  (setf (gate-observed gate) (make-hash-table :weakness :key :test 'eq))
  (values))

(defun gate-write-intent (gate target actor)
  "Decide the write intent for TARGET on behalf of ACTOR.

Unseen or confirmed absent means :CREATE-IF-ABSENT; confirmed present means
:REPLACE-IF-VERSION at the observed version."
  (let* ((owner (fs-observation-owner actor))
         (prior (and owner (gate-get gate owner (fs-target-target-key target)))))
    (if (eq (and prior (fs-observation-kind prior)) :present)
        (list :kind :replace-if-version :version (fs-observation-version prior))
        (list :kind :create-if-absent))))

(defun gate-edit-intent (gate target actor)
  "Decide the edit version guard for TARGET on behalf of ACTOR.

An unseen target, or one whose owner cannot be derived, signals FS_NOT_OBSERVED;
a confirmed absence signals FS_NOT_FOUND; a present observation supplies the
version as the compare-and-swap basis."
  (let* ((owner (fs-observation-owner actor))
         (prior (and owner (gate-get gate owner (fs-target-target-key target)))))
    (unless (and owner prior)
      (error (make-fs-error
              (format nil "edit requires reading \"~a\" first"
                      (fs-target-display-path target))
              +fs-not-observed-code+)))
    (when (eq (fs-observation-kind prior) :absent)
      (error (make-fs-error
              (format nil "cannot edit \"~a\": not found"
                      (fs-target-display-path target))
              +fs-not-found-code+)))
    (list :version (fs-observation-version prior))))

(defun gate-delete-intent (gate target actor)
  "Decide the version guard for deleting TARGET on behalf of ACTOR.

The rule is the edit gate's: an unseen target, or one whose owner cannot be
derived, signals FS_NOT_OBSERVED; a confirmed absence signals FS_NOT_FOUND; a
present observation supplies the version as the compare-and-swap basis.  Deleting
what was never read is the case this gate exists for."
  (let* ((owner (fs-observation-owner actor))
         (prior (and owner (gate-get gate owner (fs-target-target-key target)))))
    (unless (and owner prior)
      (error (make-fs-error
              (format nil "delete requires reading \"~a\" first"
                      (fs-target-display-path target))
              +fs-not-observed-code+)))
    (when (eq (fs-observation-kind prior) :absent)
      (error (make-fs-error
              (format nil "cannot delete \"~a\": not found"
                      (fs-target-display-path target))
              +fs-not-found-code+)))
    (list :version (fs-observation-version prior))))

(defun gate-observe (gate target observation actor)
  "Record an authoritative presence or absence of TARGET for ACTOR's owner.

An actor with no derivable owner records nothing, which is what leaves a direct
tool call unable to satisfy the prior-observation policy."
  (let ((owner (fs-observation-owner actor)))
    (when owner
      (gate-set gate owner (fs-target-target-key target) observation)))
  (values))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin fs-observation-policy () (ctx config)
  "Register the four `fs/*` listeners over one gate per load.

CONFIG is unused: this plugin reads no configuration and injects no service,
because it operates only on its own state.  The event names are written here
rather than imported, which the port's event bus supports: a listener is keyed by
the name's printed form, so this reaches the same list EIKONAL.HARNESS.FS.FS documents."
  (declare (ignore config))
  (let ((gate (make-observed-state-gate)))
    (cordis:context-effect
     ctx
     (lambda ()
       (lambda ()
         (gate-clear gate)
         nil))
     "fs-observation-policy observed-state teardown")
    ;; Both waterfalls occupy the single decision slot: the continuation is
    ;; accepted and never called, which is what makes this listener the decision.
    (cordis:context-on ctx 'fs/write-intent
                       (lambda (target actor next)
                         (declare (ignore next))
                         (gate-write-intent gate target actor)))
    (cordis:context-on ctx 'fs/edit-intent
                       (lambda (target actor next)
                         (declare (ignore next))
                         (gate-edit-intent gate target actor)))
    (cordis:context-on ctx 'fs/delete-intent
                       (lambda (target actor next)
                         (declare (ignore next))
                         (gate-delete-intent gate target actor)))
    ;; `fs/observed` must stay synchronous and non-throwing: an emit does not
    ;; wait for a listener, and a successful mutation has already committed.
    (cordis:context-on ctx 'fs/observed
                       (lambda (target observation actor)
                         (gate-observe gate target observation actor)))
    nil))
