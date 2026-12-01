;;;; index.lisp --- the projection unit table and its drive
;;;;
;;;; Port of @deepseek-ai/dsh-session-projection (src/index.ts).
;;;;
;;;; The Service Definition and drive role of the session-projection capability
;;;; seam.  A domain contributes a pure synchronous fold plus declarations and an
;;;; optional client view; the registry subscribes to `session/created' and
;;;; `session/event' once, drives every registered unit over every committed
;;;; event, and serves whole current values of log-derived per-session state.
;;;;
;;;; One rule is load-bearing throughout.  A state-carrying log event must carry
;;;; the complete post-change state, never a bare delta, which is what keeps every
;;;; unit's transition trivially cheap and every served value self-describing.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' becomes SESSION-PROJECTION-REGISTRY, a plain
;;;;     DEFINE-SERVICE class that does NOT inherit `cordis:service': the adapter
;;;;     provides the instance under the consumer-visible key, and a framework
;;;;     service would be activated a second time by that provide.  The host's
;;;;     listener capability is a constructor argument; ACTIVATE subscribes to the
;;;;     two session events through it and keeps both disposers, and DEACTIVATE
;;;;     runs them in reverse.  The protocol functions are generic functions
;;;;     specialized on the class, so a consumer keeps calling
;;;;     SESSION-PROJECTION-REGISTRY-REGISTER and its siblings unchanged.
;;;;   Every entry point that registers takes the caller's context
;;;;     The original reads `this.ctx', which Cordis' traceable proxy rebinds to
;;;;     the caller, so a registration made through `scope.ctx.sessionProjections'
;;;;     belongs to that scope's fiber and unloading the scope withdraws it.  There
;;;;     is no proxy here, so REGISTER and ON-CHANGED take the registering context
;;;;     as an explicit argument — the convention EIKONAL.HARNESS.CORE.SESSION,
;;;;     EIKONAL.HARNESS.SETTINGS.SETTINGS, and EIKONAL.HARNESS.LLM.LLM already follow.  The two
;;;;     subscriptions the service itself installs are host listeners, which is
;;;;     the same edge the original's constructor has.
;;;;   A projection key is a string
;;;;     It is the key this unit's value and its checkpoint row carry, on the wire
;;;;     and in the durable projection cache, so it stays the string the original
;;;;     spells rather than becoming a symbol.  A row's own fields are keywords,
;;;;     because they are this module's vocabulary rather than the domain's, and
;;;;     the JSON writer spells a keyword key as its lowercase name — so a
;;;;     checkpoint serializes to the original's `{"ver":…,"seq":…,"val":…}'.
;;;;   The two type tables have no runtime counterpart
;;;;     `types.ts' declares `SessionProjectionMap' and
;;;;     `SessionProjectionStateMap', which exist only to be extended by domain
;;;;     packages through declaration merging.  A Common Lisp port has nothing to
;;;;     translate: a domain names its key with a string and its state with its
;;;;     own shape.
;;;;   The erased definition layer is dropped
;;;;     Upstream keeps `ErasedDefinition' beside `ProjectionDefinition' because
;;;;     the drive machinery cannot carry the registration's generics.  There are
;;;;     no generics here, so the definition a caller builds is the definition the
;;;;     drive holds.
;;;;   `Object.is' is EQ
;;;;     Both are the reference comparison, which is what the two gates — changed
;;;;     state, changed raw view — are for.  They differ on numbers: upstream's
;;;;     also calls two equal floats the same, so a unit whose `apply' recomputed
;;;;     an equal number instead of returning its argument would notify here where
;;;;     upstream suppresses it.  The unit contract is to return the same
;;;;     reference when an event is not the unit's, so no conforming unit is in
;;;;     that position.
;;;;   An absent view slot is a fresh cons, not `undefined'
;;;;     NIL cannot play that role, because a wire view is JSON and JSON null is
;;;;     NIL here; *NO-VIEW* is the marker, and no view can be EQ to it.
;;;;   `structuredClone' is SNAPSHOT-JSON-VALUE, and a non-JSON state is refused
;;;;     Both take the detaching copy a checkpoint needs.  Upstream's clone accepts
;;;;     anything and leaves the read side to refuse a state its schema no longer
;;;;     matches; here a state that is not lossless JSON is refused where it is
;;;;     checkpointed, because the copy that would otherwise be written into the
;;;;     durable cache is null.
;;;;   A `keys' filter tells an absent list from an empty one
;;;;     Upstream compares against `undefined', where an empty array selects
;;;;     nothing.  NIL is both here, so the readers that take a filter also ask
;;;;     whether the argument was supplied.
;;;;   Registration order is kept explicitly
;;;;     `Map' and `Set' promise insertion order, which the drive, the served value
;;;;     order, and the checkpoint all follow.  A hash table has none, so the key
;;;;     order is kept beside the table, and a delete-then-add moves a key to the
;;;;     end exactly as a Map does.
;;;;   No invariant companion
;;;;     Upstream publishes none for this package either: its README records that
;;;;     the drive relation would require re-running the drive to check, and the
;;;;     served-value relation lives on each carrier's wire path.

(in-package #:eikonal.harness.native.session-projection)

;;; ---------------------------------------------------------------------------
;;; The service name and the absent-view marker
;;; ---------------------------------------------------------------------------

(defconstant +session-projections-service-name+ 'session-projections
  "The name the native service registers under, as a native context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart, so the name is one
exported symbol every consumer imports rather than one string each spells.

The value is a symbol of this package, so the composition's row maps the native
keyword to the consumer-visible
EIKONAL.HARNESS.SESSION.SESSION-PROJECTION:+SESSION-PROJECTIONS-SERVICE-NAME+ through
the adapter's `:provide' alist.  A ported build that has no old tree keeps this
symbol instead, which is why the protocol names it.")

(defvar *no-view* (list :no-view)
  "The absent slot of a cell's two-view comparison buffer.

Upstream spells an absent slot `undefined', which is a value no unit's view can
return.  NIL is not, because a wire view is JSON and JSON null is NIL here, so the
marker is a fresh cons that no view can be EQ to.")

;;; ---------------------------------------------------------------------------
;;; One domain's projection unit
;;; ---------------------------------------------------------------------------

(defstruct (projection-definition (:constructor %make-projection-definition))
  "One domain's state-driven computation unit: a pure synchronous fold plus
declarations and an optional client view, never an opaque getter.

The registry drives APPLY on every committed session event; the domain holds no
subscriptions and owns only the computation.  Every function must be synchronous —
an asynchronous unit would tear the carriers' consistency cut — and the state must
be plain JSON, which is the persisted-cache precondition."
  (key nil)
  (state-schema nil)
  (init nil)
  (apply nil)
  (wire-view-schema nil)
  (wire-view nil)
  (state-version 0))

(defun make-projection-definition (&key key state-schema init apply
                                        wire-view-schema wire-view state-version)
  "Build one domain's projection unit.

KEY is the projection key, a string: it is the object key this unit's served value
and its checkpoint row carry, on the wire and in the durable projection cache, so
it stays the string the original spells.

STATE-SCHEMA validates persisted state before it seeds a fold.  It is called as
(FUNCALL STATE-SCHEMA VALUE) and signals when VALUE is not that state, which is
the original's `schema.parse'.

INIT answers the state for the empty log and its immutable session metadata.  It
takes the session header and the exact fork-inherited prefix length, and must not
infer that cut from the first live sequence number or from `session/end-seed'.

APPLY is the pure transition, called as (FUNCALL APPLY STATE EVENT).  A unit
uninterested in an event must answer the SAME state reference: an unchanged
reference produces no downstream work.

WIRE-VIEW-SCHEMA and WIRE-VIEW are the client view — a schema validating the wire
payload, and a state-to-wire function.  A unit that states neither is host-only and
is omitted from client snapshots while still being checkpointed.  The two are
stated together or not at all.

STATE-VERSION is the persisted-cache invalidation version: bump it whenever the
serialized state fields or the fold semantics change, so rows persisted by an older
unit are discarded rather than forward-applied into garbage.  REGISTER refuses a
version that is not a non-negative integer."
  (%make-projection-definition :key key
                               :state-schema state-schema
                               :init init
                               :apply apply
                               :wire-view-schema wire-view-schema
                               :wire-view wire-view
                               :state-version state-version))

;;; ---------------------------------------------------------------------------
;;; Cells and registrations
;;; ---------------------------------------------------------------------------

(defstruct (unit-cell (:constructor %make-unit-cell))
  "One session's watermark and view buffer for one registered unit."
  (state nil)
  ;; Sequence number of the last event passed through APPLY, whether or not it
  ;; changed the state.  -1 for an empty log.
  (observed-seq -1)
  ;; The raw view results of the previous and the current state.  An absent slot
  ;; holds *NO-VIEW*; the buffer is what lets the drive suppress a publication
  ;; whose raw view reference did not move.
  (views (vector *no-view* *no-view*)))

(defstruct (registration (:constructor %make-registration (definition cells refs)))
  "One live registration: a unit plus its per-session cells.

CELLS is keyed by session and held weakly, as the original's WeakMap is: the
registry outlives every session it projects, so a collected session's cell is worth
nothing.

REFS counts the live registrants sharing this unit.  One definition already serves
every session — the cells are keyed by session — while registrants are per-session:
an agent preset mounts the same tool package once per agent, so N sessions on one
preset register the same key N times.  Without the count the first registrant would
own the disposer, and its session ending would strip the projection from every
other live session."
  (definition nil)
  (cells nil)
  (refs 0))

(defstruct (projection-handle (:constructor %make-projection-handle))
  "One registration's retained reader: the unit it registered and its own cells.

A handle outlives its registration, which is the whole reason it is handed out.
RELEASE is the Cordis effect wrapper that drops the unit from the registry's
drives, snapshots, and checkpoints; once it has run, STATE-OF still folds new
Session events with the original unit, so an owner that keeps a handle can read a
released projection without holding the registration open.

CELLS is this handle's own per-session fold, keyed by session and held weakly.  It
is deliberately not the registration's table: a retained reader must keep working
after the last registrant releases, and the registry drops that table at zero
references."
  (definition nil)
  (cells nil)
  (release nil)
  (released-p nil))

(defun projection-handle-state-of (handle session)
  "Read SESSION's state through HANDLE, folding any events since the last read.

Answers the live state value; the caller must not mutate it.  Works while the
registration is live and after it is released, which is the replacement for the
registry-level STATE-OF: a handle names its unit, so it never has to answer
`unregistered' for a key another plugin owns."
  (unit-cell-state (%cell-in session
                             (projection-handle-definition handle)
                             (projection-handle-cells handle))))

(defun projection-handle-dispose (handle)
  "Release HANDLE's registration, keeping the reader valid.

Idempotent: a second call is a no-op, and a handle whose owning fiber already
unloaded is already released.  The cells stay, so a late STATE-OF still folds the
events appended after release."
  (unless (projection-handle-released-p handle)
    (let ((release (projection-handle-release handle)))
      (setf (projection-handle-release handle) nil)
      (when release (funcall release)))
    (setf (projection-handle-released-p handle) t))
  nil)

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(define-service session-projection-registry
    (:documentation
     "The projection unit table and its drive, as a native service.

Every committed event passes every registered unit's APPLY (eager drive).  A
changed state reference computes the next client view, and the change feed is
notified only when that raw result changes by EQ.  Cells build lazily: a unit
registered after events flowed, or a session older than the registry, folds INIT
over the in-memory log on first touch, whether that touch is an event or a read.

ON is the host's listener capability: ACTIVATE subscribes to `session/created' and
`session/event' through it and keeps both disposers, and DEACTIVATE runs them in
reverse.  The service is a plain CLOS class, not a Cordis service, because the
adapter provides the instance under the consumer-visible key and Cordis would
otherwise try to activate it a second time.  A registration still belongs to the
fiber of the context its caller hands REGISTER; that is the one Cordis facility
this seam keeps, because the protocol's CTX argument is the caller's own scope.")
  ((registrations :initform (make-hash-table :test #'equal)
                  :accessor %registrations)
   (order :initform '() :accessor %order)
   (listeners :initform '() :accessor %listeners)
   (on :initarg :on :reader session-projection-registry-on)
   (disposers :initform '() :accessor session-projection-registry-disposers)))

(defmethod activate ((registry session-projection-registry))
  "Subscribe to the two session events the drive reads.

Both subscriptions are effects on the plugin fiber the host listener capability
belongs to.  A registration that fails part way withdraws the one that landed, so
the context's rollback never leaves a handler naming a dead registry."
  (let ((on (session-projection-registry-on registry))
        (disposers '())
        (success nil))
    (unwind-protect
         (progn
           (push (funcall on 'session/created
                          (lambda (session) (%session-created registry session)))
                 disposers)
           (push (funcall on 'session/event
                          (lambda (session event) (%drive registry session event)))
                 disposers)
           (setf (session-projection-registry-disposers registry) (nreverse disposers)
                 success t)
           registry)
      (unless success
        (dolist (dispose disposers)
          (funcall dispose))
        (setf (session-projection-registry-disposers registry) '())))))

(defmethod deactivate ((registry session-projection-registry))
  "Withdraw the two session subscriptions, then drop the registration tables.

A failed ACTIVATE calls this too, so an empty disposer list is harmless.  The
source's service object died with its plugin fiber; a native service object is
reused across RELOAD-SERVICE, so the per-session registrations and the change
feed are reset here rather than inherited by the next activation."
  (dolist (dispose (reverse (session-projection-registry-disposers registry)))
    (funcall dispose))
  (setf (%registrations registry) (make-hash-table :test #'equal)
        (%order registry) '()
        (%listeners registry) '()
        (session-projection-registry-disposers registry) '())
  (values))

(defun %registrations-in-order (registry)
  "The live registrations of REGISTRY, in registration order.

The original's `Map' promises insertion order and three things depend on it: the
order units are driven in, the key order of a served snapshot, and the row order of
a checkpoint.  A hash table has no order, so the key list is kept beside it."
  (loop for key in (%order registry)
        collect (gethash key (%registrations registry))))

(defun %session-created (registry session)
  "Seed a cell for every registered unit when a session with an empty log appears.

A session published with a non-empty log is not seeded: its cells build lazily from
that log, which is the same fold the seed would have done and costs nothing when
nothing reads it."
  (when (zerop (session-next-seq session))
    (dolist (registration (%registrations-in-order registry))
      (let ((cells (registration-cells registration)))
        (unless (gethash session cells)
          (setf (gethash session cells)
                (%make-unit-cell :state (%initial-state (registration-definition registration)
                                                       session)
                                 :observed-seq -1))))))
  nil)

(defun %initial-state (definition session)
  "DEFINITION's state for the empty log and SESSION's metadata."
  (funcall (projection-definition-init definition)
           (session-header session)
           (session-inherited-event-count session)))

(defgeneric session-projection-registry-register (registry ctx definition)
  (:documentation
   "Register one domain's unit, as an effect on CTX's fiber.  Answers its handle.

CTX is the registering context, which owns the registration: disposing that fiber,
or calling PROJECTION-HANDLE-DISPOSE on the answer, removes the key — and the
unit's cached cells — from subsequent drives and snapshots.  Registrants sharing a
key share one unit and are counted, so the key survives until the last one unloads.

The answer is a PROJECTION-HANDLE rather than the Cordis disposer: it names its
unit, so a retained owner keeps reading after the registration is released instead
of asking the registry for a key another plugin may now own.  A caller that only
wants to release the registration calls PROJECTION-HANDLE-DISPOSE; the owning
fiber's unload still releases it, and marks the handle released.

Signals when the key is not a non-empty string, when STATE-VERSION is not a
non-negative integer, when a client view is stated without its schema or the other
way round, and when the key is already registered at a different STATE-VERSION —
the one incompatibility a runtime comparison can name, since everything else about
a definition is functions."))

(defmethod session-projection-registry-register
    ((registry session-projection-registry) ctx definition)
  (let ((key (projection-definition-key definition))
        (state-version (projection-definition-state-version definition)))
    (unless (and (stringp key) (plusp (length key)))
      (error 'projection-key-shape-error :key key))
    (unless (and (integerp state-version) (not (minusp state-version)))
      (error 'projection-state-version-shape-error
             :key key :state-version state-version))
    (unless (eq (and (projection-definition-wire-view definition) t)
                (and (projection-definition-wire-view-schema definition) t))
      (error 'projection-view-pairing-error :key key))
    (let ((handle (%make-projection-handle
                   :definition definition
                   :cells (make-hash-table :test #'eq :weakness :key))))
      (setf (projection-handle-release handle)
            (context-effect
             ctx
             (lambda ()
               (let ((existing (gethash key (%registrations registry))))
                 (if existing
                     (progn
                       (unless (= (projection-definition-state-version
                                   (registration-definition existing))
                                  state-version)
                         (error 'projection-key-version-conflict-error
                                :key key
                                :existing-state-version (projection-definition-state-version
                                                         (registration-definition existing))
                                :state-version state-version))
                       (incf (registration-refs existing)))
                     (progn
                       (setf (gethash key (%registrations registry))
                             (%make-registration definition
                                                 (make-hash-table :test #'eq :weakness :key)
                                                 1))
                       (setf (%order registry) (append (%order registry) (list key))))))
               ;; The cleanup runs either from the returned disposer or from the
               ;; owning fiber's unload; both must leave the handle readable.
               (lambda ()
                 (setf (projection-handle-released-p handle) t)
                 (let ((live (gethash key (%registrations registry))))
                   (when live
                     (decf (registration-refs live))
                     (when (zerop (registration-refs live))
                       (remhash key (%registrations registry))
                       (setf (%order registry) (remove key (%order registry) :test #'equal))))
                   nil)))
             "sessionProjections.register()"))
      handle)))

(defgeneric session-projection-registry-on-changed (registry ctx listener)
  (:documentation
   "Subscribe LISTENER to the change feed, as an effect on CTX's fiber.

LISTENER is called as (LISTENER SESSION KEY VALUE SEQ) once per client-visible unit
whose raw view changed by EQ, per committed event.  VALUE is the schema-validated
output and SEQ the unit's watermark at emission, which is the sequence number of
the event that caused the change.

A listener registered twice is one listener, as a `Set' makes it: the first
disposer removes it."))

(defmethod session-projection-registry-on-changed
    ((registry session-projection-registry) ctx listener)
  (context-effect
   ctx
   (lambda ()
     (unless (member listener (%listeners registry) :test #'eq)
       (setf (%listeners registry) (append (%listeners registry) (list listener))))
     (lambda ()
       (setf (%listeners registry) (remove listener (%listeners registry) :test #'eq))
       nil))
   "sessionProjections.onChanged()"))

(defgeneric session-projection-registry-state-of (registry session key)
  (:documentation
   "Read one unit's current host state, materializing every registered unit first.

Answers two values: the state, and whether KEY is registered at all — a unit's
state may be NIL, so the second value is what tells an unregistered key from a
null state, which the original's `undefined' answer does.

The answer is live; a caller must not mutate it.  Unrelated wire views are not
produced, which is what makes this the cheap read for a host-only unit."))

(defmethod session-projection-registry-state-of
    ((registry session-projection-registry) session key)
  (let ((registration (gethash key (%registrations registry))))
    (when registration
      (%materialize-cells registry session)
      (values (unit-cell-state (%cell-in session (registration-definition registration)
                                            (registration-cells registration)))
              t))))

(defgeneric session-projection-registry-snapshot
    (registry session &optional keys)
  (:documentation
   "One consistent cut over every registered client-visible unit for SESSION.

Every value and the cut reflect the same log position, so a carrier can pair the
state with the matching history.  KEYS, when supplied, selects which client-visible
outputs to serve; state materialization stays complete either way, and an empty
KEYS selects nothing — which is why the supplied flag is separate from the value,
the original's `keys === undefined' against an empty array.

Answers a record (:AS-OF-SEQ N :VALUES OBJECT), where the values object is keyed by
projection key, is +EMPTY-OBJECT+ when no selected client-visible unit is
registered, and whose every value has passed its unit's view schema before leaving.
N is the sequence number of the last event every value reflects, -1 for an empty
log."))

(defmethod session-projection-registry-snapshot ((registry session-projection-registry) session
                                             &optional (keys nil keys-supplied-p))
  (let ((values '()))
    (%materialize-cells registry session)
    ;; PREPENDED and reversed at the end, so the spine is consed once per served
    ;; value rather than copied once per served value.
    (dolist (registration (%registrations-in-order registry))
      (let ((definition (registration-definition registration)))
        (when (and (projection-definition-wire-view definition)
                   (or (not keys-supplied-p)
                       (member (projection-definition-key definition) keys
                               :test #'equal)))
          (setf values
                (revappend (list (projection-definition-key definition)
                                 (%view-cell registration
                                             (%cell-in session definition
                                                       (registration-cells registration))))
                           values)))))
    (list :as-of-seq (%cursor-before (session-next-seq session))
          :values (if values (nreverse values) +empty-object+))))

(defgeneric session-projection-registry-cached-snapshot
    (registry session &optional keys)
  (:documentation
   "Read only already-materialized client-visible cells, folding no history.

Values may trail the live session and are therefore hints rather than a complete
baseline; a missing cell is omitted.  KEYS selects wire keys on the same terms as
SNAPSHOT.

Answers two values: the cut, and whether any wire cell existed.  The cut's
:AS-OF-SEQ is the LOWEST cached watermark among the served units, so it is the
position every served value covers."))

(defmethod session-projection-registry-cached-snapshot
    ((registry session-projection-registry) session
     &optional (keys nil keys-supplied-p))
  (let ((values '())
        (as-of-seq nil))
    ;; PREPENDED and reversed at the end, so the spine is consed once per served
    ;; value rather than copied once per served value.
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (key (projection-definition-key definition)))
        (when (and (projection-definition-wire-view definition)
                   (or (not keys-supplied-p) (member key keys :test #'equal)))
          (let ((cell (gethash session (registration-cells registration))))
            (when cell
              (setf values (revappend (list key (%view-cell registration cell))
                                      values))
              (when (or (null as-of-seq) (< (unit-cell-observed-seq cell) as-of-seq))
                (setf as-of-seq (unit-cell-observed-seq cell))))))))
    (when as-of-seq
      (values (list :as-of-seq as-of-seq
                    :values (if values (nreverse values) +empty-object+))
              t))))

(defgeneric session-projection-registry-checkpoint (registry session)
  (:documentation
   "State-level checkpoint of every persisted unit for SESSION.

The answer is the `key → (:VER V :SEQ S :VAL STATE)' part of the durable
`(sessionId, key, ver, seq, val)' rows, one per registered key and keyed by
projection key; it is +EMPTY-OBJECT+ when no unit is registered.

Every :VAL is a DETACHED copy, never the live cell reference: the watermark cache
is this registry's authoritative mutable state, and a caller reaching the live
reference could corrupt every subsequent snapshot and frame through it.  A row is
never authoritative, only a fold shortcut — RESTORE discards it on a version
mismatch or when it claims events past the stored log end.

Signals when a unit's state is not lossless JSON.  The unit contract forbids that
state, and the copy such a state would otherwise produce is null, which would enter
the durable cache as a silently wrong value."))

(defmethod session-projection-registry-checkpoint ((registry session-projection-registry) session)
  (let ((rows '()))
    ;; PREPENDED and reversed at the end, so the spine is consed once per row
    ;; rather than copied once per row.
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (key (projection-definition-key definition))
             (cell (%cell-in session definition (registration-cells registration))))
        (multiple-value-bind (state json-p) (snapshot-json-value (unit-cell-state cell))
          (unless json-p
            (error 'projection-state-not-json-error :key key))
          (setf rows (revappend (list key
                                      (list :ver (projection-definition-state-version definition)
                                            :seq (unit-cell-observed-seq cell)
                                            :val state))
                                rows)))))
    (if rows (nreverse rows) +empty-object+)))

(defgeneric session-projection-registry-restore-floor (registry checkpoint)
  (:documentation
   "The stored sequence number a RESTORE tail read over CHECKPOINT must start at.

CHECKPOINT is what CHECKPOINT answers, or the durable cache's equivalent of it: an
object keyed by projection key whose rows carry :VER, :SEQ, and :VAL.

One event BELOW the lowest usable watermark, where a row is usable when its :VER
matches the live unit's STATE-VERSION and an absent or mismatched row pulls the
floor to 0 — that key must refold the full log.  The one-below anchor is
load-bearing: the tail then proves how far the stored log still extends, so RESTORE
can detect a log that shrank below a row's watermark (crash-repair truncation)
instead of serving the stale row as current.  An empty tail read from the anchor
yields an end below every watermark, and the restore rejects for a full re-read.

Answers two values: the offset for the stored-log suffix read, and whether any unit
is registered — with none, no read is needed because RESTORE would serve empty
values regardless."))

(defmethod session-projection-registry-restore-floor
    ((registry session-projection-registry) checkpoint)
  (let ((floor nil))
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (row (json-object-field checkpoint (projection-definition-key definition)))
             (need (if (and row
                            (eql (getf row :ver)
                                 (projection-definition-state-version definition))
                            (integerp (getf row :seq)))
                       (max (1+ (getf row :seq)) 0)
                       0)))
        (setf floor (if floor (min floor need) need))))
    (when floor
      (values (session-log-offset (max (1- floor) 0)) t))))

(defgeneric session-projection-registry-view-checkpoint
    (registry checkpoint &optional keys)
  (:documentation
   "View CHECKPOINT's rows without any log read.

For every registered client-visible unit whose row's :VER matches, serve the
schema-validated view of the schema-validated stored state; a mismatched,
malformed, or absent row leaves its key absent, which a cold or listing consumer
reads as not-yet-available while a fuller read path refolds it.  KEYS selects wire
keys on the same terms as SNAPSHOT.

This is the zero-I/O rung of the read ladder: values are as stale as their rows and
never wrong.  The answer is +EMPTY-OBJECT+ when no key has a usable row."))

(defmethod session-projection-registry-view-checkpoint
    ((registry session-projection-registry) checkpoint
     &optional (keys nil keys-supplied-p))
  (let ((values '()))
    ;; PREPENDED and reversed at the end, so the spine is consed once per served
    ;; value rather than copied once per served value.
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (key (projection-definition-key definition)))
        (when (and (projection-definition-wire-view definition)
                   (or (not keys-supplied-p) (member key keys :test #'equal)))
          (let ((row (json-object-field checkpoint key)))
            (when (and row
                       (eql (getf row :ver) (projection-definition-state-version definition)))
              (multiple-value-bind (state parsed-p)
                  (handler-case
                      (values (funcall (projection-definition-state-schema definition)
                                       (getf row :val))
                              t)
                    (error () (values nil nil)))
                (when parsed-p
                  (setf values (revappend (list key (%view-of definition state))
                                          values)))))))))
    (if values (nreverse values) +empty-object+)))

(defgeneric session-projection-registry-restore
    (registry checkpoint events base-seq header inherited-event-count)
  (:documentation
   "Cold read: fold every persisted unit over a stored log suffix.

This is the one read recipe — cached state, forward tail replay, view — applied
without a live session.  EVENTS is the stored events with sequence number at or
past BASE-SEQ, in order, as a vector; call it with the slice a stored-log read
answered for RESTORE-FLOOR and that same floor as BASE-SEQ.  The floor's one-below
anchor makes the supplied end honest, so a shrunk log is detected here.

A row is usable when its :VER matches the live unit's STATE-VERSION, it does not
predate BASE-SEQ, and it does not claim events past the supplied end.  An unusable
row is discarded and its key refolds from INIT, which is only sound over the full
log, so a discarded row with a non-zero BASE-SEQ signals — the caller re-reads from
sequence 0, which is what a crash-repair truncation that shrank the log below a
row's watermark requires.

Answers a record (:SNAPSHOT (:AS-OF-SEQ N :VALUES OBJECT) :CHECKPOINT OBJECT): the
cut at the supplied log end, plus the refreshed rows at that cut, ready for a
durable write-back.  N is the last supplied event's sequence number, or BASE-SEQ
minus one for an empty tail."))

(defmethod session-projection-registry-restore
    ((registry session-projection-registry) checkpoint events base-seq
     header inherited-event-count)
  (let* ((count (length events))
         (end-seq (if (plusp count)
                      (event-seq (aref events (1- count)))
                      (%cursor-before base-seq)))
         (before-base (%cursor-before base-seq))
         (values '())
         (refreshed '()))
    ;; Both accumulators are PREPENDED and reversed at the end, so each spine is
    ;; consed once per unit rather than copied once per unit.
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (key (projection-definition-key definition))
             (state-version (projection-definition-state-version definition))
             (row (json-object-field checkpoint key))
             (usable (and row
                          (eql (getf row :ver) state-version)
                          (integerp (getf row :seq))
                          (>= (getf row :seq) before-base)
                          (<= (getf row :seq) end-seq))))
        (when (and (not usable) (plusp base-seq))
          (error 'projection-restore-row-unusable-error :key key :base-seq base-seq))
        (let ((state (if usable
                         (funcall (projection-definition-state-schema definition)
                                  (getf row :val))
                         (funcall (projection-definition-init definition)
                                  header inherited-event-count))))
          (loop for index from (if usable (1+ (- (getf row :seq) base-seq)) 0)
                below count
                do (let ((event (aref events index)))
                     (unless (= (event-seq event) (+ base-seq index))
                       (error 'projection-restore-gap-error
                              :key key :seq (+ base-seq index)))
                     (setf state (funcall (projection-definition-apply definition)
                                          state event))))
          (when (projection-definition-wire-view definition)
            (setf values (revappend (list key (%view-of definition state)) values)))
          (setf refreshed (revappend (list key (list :ver state-version
                                                     :seq end-seq
                                                     :val state))
                                     refreshed)))))
    (list :snapshot (list :as-of-seq end-seq
                          :values (if values (nreverse values) +empty-object+))
          :checkpoint (if refreshed (nreverse refreshed) +empty-object+))))

(defgeneric session-projection-registry-hydrate (registry session checkpoint events base-seq)
  (:documentation
   "Restore an exact cut and install its states on the supplied prepared SESSION.

A later publication reuses these cells; ordinary live reads and the event drive
advance any constructor-owned suffix exactly once, so a session that was hydrated
does not refold what it already covers.

Answers all projection values at the supplied cut, as SNAPSHOT does.  When every
registered unit's cell already sits at that cut the cells are read as they are; the
supplied rows are then not consulted."))

(defmethod session-projection-registry-hydrate
    ((registry session-projection-registry) session checkpoint events base-seq)
  (let* ((count (length events))
         (end-seq (if (plusp count)
                      (event-seq (aref events (1- count)))
                      (%cursor-before base-seq)))
         (complete t))
    (dolist (registration (%registrations-in-order registry))
      (let ((cell (gethash session (registration-cells registration))))
        (unless (and cell (= (unit-cell-observed-seq cell) end-seq))
          (setf complete nil)
          (return))))
    (if complete
        (let ((values '()))
          ;; PREPENDED and reversed at the end, so the spine is consed once per
          ;; served value rather than copied once per served value.
          (dolist (registration (%registrations-in-order registry))
            (when (projection-definition-wire-view (registration-definition registration))
              (setf values
                    (revappend (list (projection-definition-key
                                      (registration-definition registration))
                                     (%view-cell registration
                                                 (gethash session
                                                          (registration-cells
                                                           registration))))
                               values))))
          (list :as-of-seq end-seq :values (if values (nreverse values) +empty-object+)))
        (let* ((restored (session-projection-registry-restore
                          registry checkpoint events base-seq
                          (session-header session)
                          (session-inherited-event-count session)))
               (refreshed (getf restored :checkpoint)))
          (dolist (registration (%registrations-in-order registry))
            (let ((row (json-object-field refreshed
                                          (projection-definition-key
                                           (registration-definition registration)))))
              (when row
                (let ((cell (gethash session (registration-cells registration))))
                  (unless (and cell (> (unit-cell-observed-seq cell) (getf row :seq)))
                    (setf (gethash session (registration-cells registration))
                          (%make-unit-cell :state (getf row :val)
                                          :observed-seq (getf row :seq))))))))
          (getf restored :snapshot)))))

;;; ---------------------------------------------------------------------------
;;; The drive
;;; ---------------------------------------------------------------------------

(defun %cursor-before (offset)
  "The inclusive cursor immediately before OFFSET.

A log offset is a gap or prefix length, so 0 is before the first event and the
cursor there is -1."
  (if (zerop offset) -1 (1- offset)))

(defun %materialize-cells (registry session)
  "Materialize every registered unit's cell at SESSION's current cursor."
  (dolist (registration (%registrations-in-order registry))
    (%cell-in session
              (registration-definition registration)
              (registration-cells registration)))
  nil)

(defun %build-cell (definition header inherited-event-count events)
  "Fold DEFINITION from INIT over EVENTS, answering a cell watermarked at the last
folded event, or at -1 when EVENTS is empty."
  (let ((state (funcall (projection-definition-init definition)
                        header inherited-event-count))
        (count (length events)))
    (loop for index from 0 below count
          do (setf state (funcall (projection-definition-apply definition)
                                  state (aref events index))))
    (%make-unit-cell :state state
                     :observed-seq (if (plusp count)
                                       (event-seq (aref events (1- count)))
                                       -1))))

(defun %cell-in (session definition cells)
  "Read, or lazily build, DEFINITION's cell for SESSION in CELLS.

A cell that does not exist yet folds the whole in-memory log, which is what makes a
unit registered after events flowed, or a session older than the registry, serve
the same value as one that was driven.  An existing cell is advanced to the
session's current cursor first, because a session may have appended without the
drive reaching this unit.

CELLS is whichever table owns the reader: the registration's while it lives, or a
retained handle's after the registration is released.  The two are separate so a
handle keeps reading without keeping the unit registered."
  (let ((cell (gethash session cells)))
    (if cell
        (progn
          (%advance-cell definition cell session
                         (%cursor-before (session-next-seq session)))
          cell)
        (setf (gethash session cells)
              (%build-cell definition
                           (session-header session)
                           (session-inherited-event-count session)
                           (session-events session 0 nil :decode nil))))))

(defun %shift-views (cell)
  "Slide CELL's view buffer one step: the current raw view becomes the previous one.

The slot the current view held becomes absent, because no view has been computed
for the state that is about to replace this one."
  (let ((views (unit-cell-views cell)))
    (setf (aref views 0) (aref views 1)
          (aref views 1) *no-view*)))

(defun %advance-cell (definition cell session through-seq)
  "Advance CELL through the contiguous prefix of SESSION ending at THROUGH-SEQ.

Signals when the log is not contiguous under the watermark, which a live session
cannot be and a detached one can if it was built from a log with a gap."
  (when (< (unit-cell-observed-seq cell) through-seq)
    (loop for seq from (1+ (unit-cell-observed-seq cell)) to through-seq
          do (let ((event (session-at session seq :decode nil)))
               (unless (and event (= (event-seq event) seq))
                 (error 'projection-advance-gap-error
                        :key (projection-definition-key definition) :seq seq))
               (let* ((previous (unit-cell-state cell))
                      (next (funcall (projection-definition-apply definition)
                                     previous event)))
                 (unless (eq next previous)
                   (%shift-views cell))
                 (setf (unit-cell-state cell) next
                       (unit-cell-observed-seq cell) seq)))))
  nil)

(defun %drive (registry session event)
  "Eager drive: pass one committed EVENT through every registered unit.

A client-visible unit whose raw view reference moved notifies the change feed with
its schema-validated view and the causing sequence number.  A unit whose cell does
not exist yet folds the history before this event first, so a unit registered
mid-stream sees the whole log exactly once."
  (let ((seq (event-seq event)))
    (dolist (registration (%registrations-in-order registry))
      (let* ((definition (registration-definition registration))
             (cells (registration-cells registration))
             (cell (gethash session cells)))
        (when (or (null cell) (< (unit-cell-observed-seq cell) seq))
          (if cell
              (%advance-cell definition cell session (if (zerop seq) -1 (1- seq)))
              (setf cell (%build-cell definition
                                      (session-header session)
                                      (session-inherited-event-count session)
                                      (session-events session 0 seq :decode nil))
                    (gethash session cells) cell))
          (let* ((previous (unit-cell-state cell))
                 (next (funcall (projection-definition-apply definition)
                                previous event))
                 (changed (not (eq next previous)))
                 (wire-view (projection-definition-wire-view definition)))
            (setf (unit-cell-state cell) next
                  (unit-cell-observed-seq cell) seq)
            (when (and changed wire-view)
              (let ((views (unit-cell-views cell)))
                (setf (aref views 0) (aref views 1))
                (if (%listeners registry)
                    (progn
                      (setf (aref views 1) (funcall wire-view next))
                      ;; An unchanged raw view keeps the previous comparison
                      ;; value, so a publication is suppressed across a state
                      ;; change that a client cannot see.
                      (unless (eq (aref views 0) (aref views 1))
                        (let ((value (funcall (projection-definition-wire-view-schema
                                               definition)
                                              (aref views 1))))
                          (dolist (listener (%listeners registry))
                            (funcall listener session
                                     (projection-definition-key definition)
                                     value seq)))))
                    ;; No listener, so no view is computed at all: the slot goes
                    ;; absent, which is what makes the next state change publish.
                    (setf (aref views 1) *no-view*)))))))))
  nil)

(defun %view-of (definition state)
  "DEFINITION's schema-validated wire value for STATE."
  (funcall (projection-definition-wire-view-schema definition)
           (funcall (projection-definition-wire-view definition) state)))

(defun %view-cell (registration cell)
  "One schema-validated wire value for REGISTRATION's CELL."
  (%view-of (registration-definition registration) (unit-cell-state cell)))
