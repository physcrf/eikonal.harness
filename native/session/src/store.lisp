;;;; store.lisp --- the in-memory session store, published as `sessions'
;;;;
;;;; Port of the `SessionStore' half of packages/core/session/src/index.ts.
;;;;
;;;; The store owns every live session: it publishes them, routes their events,
;;;; tears them down with the fiber that created them, and forks them.  Persistence
;;;; is deliberately absent — a session-log writer attaches to the `session/event'
;;;; feed and drains on `session/flush', and a session published outside such a
;;;; lifecycle persists nothing.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Every entry point takes the reading context
;;;;     The original reads `this.ctx`, which Cordis' traceable proxy rebinds to
;;;;     the caller, so a session created through `scope.ctx.sessions.create()'
;;;;     is owned by that scope's fiber and its events are routed to that scope.
;;;;     There is no proxy here, so the context is an explicit argument — the
;;;;     convention EIKONAL.HARNESS.SETTINGS.SETTINGS and EIKONAL.HARNESS.LLM.LLM already follow.  The
;;;;     entry points that read it are CREATE, ENTER, FORK, and
;;;;     REGISTER-MESSAGE-PROJECTION; ANNOUNCE and FLUSH do not, because each
;;;;     dispatches through the carrier ENTER captured.
;;;;   The live table is an ordered alist
;;;;     `Map' keeps insertion order and `list()' promises creation order.  An
;;;;     alist is what CL spells an ordered map with; a hash table would lose the
;;;;     order, and the store holds a handful of sessions.
;;;;   `create()' rolls back by hand
;;;;     Upstream runs `ctx.effect(function* () { yield enter(session);
;;;;     announce(session) })', whose generator machinery disposes the yielded
;;;;     detach when `announce' throws.  A Common Lisp FIBER-EFFECT only drains
;;;;     disposers its body RETURNED, and the detach is returned after the
;;;;     announce, so the rollback is written out: enter, announce, and run the
;;;;     detach before re-signalling.  Without it a throwing `session/created'
;;;;     listener would leak the store entry and its publication hooks.
;;;;   `flush()' is synchronous
;;;;     Upstream is `async flush(): Promise<boolean>' over `Promise.allSettled'.
;;;;     A Common Lisp listener returns a value rather than a promise, so every
;;;;     listener runs, the first failure is remembered, and the answer — whether
;;;;     any listener took part — is immediate.  This is the interface a
;;;;     persistence plugin implements.
;;;;   The service name is a symbol, and it is exported
;;;;     A context resolves a service by whatever key it was provided under
;;;;     (`(context-get ctx 'settings)'), and `equal' keeps a symbol and a string
;;;;     apart, so the name is the symbol +SESSIONS-SERVICE-NAME+ rather than the
;;;;     string "sessions", and it is exported so a caller in another package
;;;;     resolves the same symbol instead of interning its own.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' becomes SESSION-STORE, a plain DEFINE-SERVICE class
;;;;     that does NOT inherit `cordis:service': the compat adapter provides the
;;;;     instance under the consumer-visible key, and a framework service would be
;;;;     activated a second time by that provide (docs/migration-playbook.md
;;;;     §2.8).  The store resolves no service of its own — every entry point that
;;;;     needs one takes the caller's context — so its only constructor argument
;;;;     is the DEFINE-SERVICE default.  ACTIVATE resets the disposer list and
;;;;     DEACTIVATE runs it reversed.  A message projection is still registered
;;;;     through the CALLER's context with CONTEXT-EFFECT, so the registration
;;;;     belongs to the fiber that made it rather than to this object.
;;;;   The `typert' injection block is not ported
;;;;     Upstream registers a lookup that resolves a session id to a live
;;;;     session.  The `dsh-typert-protocol' service does not exist in this port,
;;;;     so `ctx.inject([...])' would never run its callback; see section six of
;;;;     `log.md'.

(in-package #:eikonal.harness.native.session)

(defconstant +sessions-service-name+ 'sessions
  "The name the store registers under, as a context key.

See the file header for why this is a symbol rather than the original's string.

The value is a symbol of this package, so the composition's row maps the native
keyword `:session-store' to this key through the compat adapter's `:provide'
alist, and a consumer that switches to EIKONAL.HARNESS.NATIVE.SESSION imports this
constant rather than interning its own.")

(define-condition session-fork-error (error)
  ((message :initarg :message :reader session-fork-error-message)
   (code :initarg :code :reader session-fork-error-code))
  (:report (lambda (condition stream)
             (write-string (session-fork-error-message condition) stream)))
  (:documentation
   "A rejected fork, with the code that says which rule refused it.

SESSION-NOT-FOUND means the fork source id is unknown to the live store;
SESSION-NOT-LIVE means it names a session object that is not the store's live
instance; SESSION-ALREADY-EXISTS means the requested child id is taken;
INVALID-BOUNDARY means the boundary is not a contiguous existing sequence number;
OPEN-TURN means the selected prefix ends inside a turn that never closed."))

(define-service session-store
    (:documentation
     "The in-memory session store, registered as the `sessions' service.

Sessions created here are owned by the calling fiber: disposing that fiber stops
their event notification and removes them from the store.  An agent whose session
must be torn down IN ORDER with its own loop should not use CREATE — it should
fold PREPARE, ENTER, and ANNOUNCE into its own effect, so the loop's final events
are published before the store attachment ends.

The class is a plain native service, not a Cordis service: a composition
constructs one and the adapter provides the instance under
+SESSIONS-SERVICE-NAME+, so the class itself pins no framework service name.  It
has no service dependency — the context that owns a session, a fork, or a
projection registration arrives as an explicit argument to CREATE, FORK, and
REGISTER-MESSAGE-PROJECTION — so its constructor needs nothing but the
DEFINE-SERVICE default.

ACTIVATE resets the disposer list and DEACTIVATE runs it reversed.  The store owns
no registration of its own today: its projections and its live table are the
callers' effects, and a projection registration is made with CONTEXT-EFFECT on the
registering context.  The empty list is still the contract that makes a partial
ACTIVATE safe to roll back, and a future activation step that installs a listener
pushes its disposer here.")
  ((entries :initform '() :accessor session-store-entries)
   (counter :initform 0 :accessor session-store-counter)
   (projections :initform (make-projection-list) :accessor session-store-projections)
   (disposers :initform '() :accessor session-store-disposers)))

(defmethod activate ((store session-store))
  "Start STORE and reset its disposer list.

The store owns no registration of its own, so the list starts empty.  A future
activation step that installs a listener or a subscription pushes each disposer
here and DEACTIVATE runs them reversed; the empty case is still the same contract.
The live table is NOT reset: a session entered through another object's fiber
stays published across a RELOAD-SERVICE, which is the one thing that preserves its
object identity."
  (setf (session-store-disposers store) '())
  store)

(defmethod deactivate ((store session-store))
  "Run every disposer STORE owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
store registers nothing itself.  The live table and the projection list are left
alone, for the same reason ACTIVATE does not reset them."
  (dolist (dispose (reverse (session-store-disposers store)))
    (funcall dispose))
  (setf (session-store-disposers store) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The live table
;;; ---------------------------------------------------------------------------
;;; An alist keyed by session id, ordered by publication.  The store is small
;;; enough that the linear scan is cheaper than keeping a second structure in
;;; step, and creation order is part of LIST's contract.

(defun %store-entry (store id)
  "The live entry for ID, or NIL."
  (cdr (assoc id (session-store-entries store) :test #'equal)))

(defun %store-add (store id entry)
  "Publish ENTRY under ID at the end of the order."
  (setf (session-store-entries store)
        (append (session-store-entries store) (list (cons id entry))))
  entry)

(defun %store-remove (store id)
  "Drop ID from the live table."
  (setf (session-store-entries store)
        (remove id (session-store-entries store) :key #'car :test #'equal))
  nil)

(defun %live-entry-for (store session)
  "The exact live entry for SESSION, signalling when it is not live.

A detached or prepared object rejects: only a session this store entered, and
still holds, has a publication carrier and a disposal edge."
  (let ((entry (gethash session *attachments*)))
    (unless (and entry
                 (eq (%store-entry store (session-entry-id entry)) entry))
      (error 'session-not-live-error :id (session-id session)))
    entry))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(defun %emit-disposed (entry)
  "Emit the paired teardown notification, containing every listener failure.

The dispatch arguments and the listener arguments are two SEPARATE lists, as they
are in the original: the dispatch array is handed to the `internal/dispatch'
listeners, which are framework instrumentation and may rewrite it, and an
observer must not be able to have the disposed session substituted under it.
SESSION-APPEND and SESSION-STORE-ANNOUNCE build their lists the same way."
  (let ((session (session-entry-session entry)))
    (handler-case
        (%invoke-contained-session-observers
         entry 'session/disposed (list session)
         (%collect-session-callbacks (session-entry-carrier entry)
                                     'session/disposed (list session)))
      (error (condition)
        (logger-warn
         (context-logger (session-entry-emit-ctx entry))
         "~a"
         (format nil "session ~s: session/disposed dispatch threw: ~a"
                 (session-entry-id entry) (princ-to-string condition)))))))

(defun %detach-entered (entry)
  "Remove one exact entered session, emitting its paired disposal when announced."
  (setf (session-entry-detach-requested entry) nil)
  (let ((store (session-entry-store entry))
        (id (session-entry-id entry)))
    ;; A stale capability cannot remove observers or storage belonging to a
    ;; later same-id lifecycle.
    (unless (eq (%store-entry store id) entry)
      (return-from %detach-entered nil))
    (%store-remove store id)
    (when (session-entry-announced entry)
      (%emit-disposed entry))
    ;; A session that leaves the store does NOT regain an independent write
    ;; right: the tombstone keeps refusing appends.  The session reference is
    ;; dropped so the weak-key table can collect the pair together.
    (setf (session-entry-detached entry) t
          (session-entry-carrier entry) nil
          (session-entry-emit-ctx entry) nil
          (session-entry-session entry) nil)))

(defun session-store-enter (store ctx session)
  "Enter a prepared SESSION into STORE and answer its detach disposer.

CTX is the entering context: the carrier every one of SESSION's events is routed
through is built from its scope, so a session entered through a scoped context
publishes to that scope's listeners and to its ancestors'.

The disposer removes the publication hooks and the store entry; it does NOT emit
`session/created', which is ANNOUNCE's job, and the caller yields this disposer
inside its effect before announcing so a throwing creation listener rolls the
attach back instead of leaking it.

The id is re-checked for a duplicate: PREPARE and ENTER are separate public
primitives and a caller may interleave arbitrary work between them, so a stale
prepared session must not overwrite a live entry of the same id — its detach
would later remove the real session.

When called from a synchronous `session/created' listener, removal and disposal
wait until that creation dispatch unwinds."
  (let* ((id (session-id session))
         (carrier (scope-target ctx session (scope-of ctx))))
    (when (%store-entry store id)
      (error 'session-exists-error :id id))
    (let ((existing (gethash session *attachments*)))
      (when (and existing (not (session-entry-detached existing)))
        (error 'session-attached-error :id id)))
    (let ((entry (%make-session-entry :store store
                                      :id id
                                      :session session
                                      :carrier carrier
                                      :emit-ctx ctx)))
      (setf (session-entry-detach entry) (lambda () (%detach-entered entry)))
      (%store-add store id entry)
      (setf (gethash session *attachments*) entry)
      (let ((entered t))
        (lambda ()
          (when entered
            (setf entered nil)
            ;; A lifecycle listener may own the advanced detach capability, so
            ;; the entry and its hooks stay live until the synchronous creation
            ;; or append publication unwinds; then the paired disposal is
            ;; published.
            (if (or (session-entry-announcing entry)
                    (session-entry-appending entry))
                (setf (session-entry-detach-requested entry) t)
                (%detach-entered entry))))))))

(defun session-store-announce (store session)
  "Emit `session/created' exactly once for an entered SESSION.

Separate from ENTER so the caller can yield the detach disposer first; see
SESSION-STORE-ENTER for the rollback that buys.  A synchronous listener throw
propagates and vetoes publication — the paired disposal edge is emitted by the
detach the caller already holds.  Signals when SESSION is not live or its
announcement already began, including a reentrant call from a creation listener."
  (let ((entry (%live-entry-for store session)))
    (when (or (session-entry-announced entry)
              (session-entry-announcing entry))
      (error 'session-announced-error :id (session-entry-id entry)))
    ;; Mark before emit: the dispatch may deliver to earlier listeners and then
    ;; throw, and the rollback must still pair that partial creation with a
    ;; disposal.  A listener cannot recursively create a second lifecycle edge.
    (setf (session-entry-announced entry) t
          (session-entry-announcing entry) t)
    (unwind-protect
         (let ((session (session-entry-session entry)))
           (dolist (callback (%collect-session-callbacks
                              (session-entry-carrier entry) 'session/created
                              (list session)))
             (funcall callback session)))
      (setf (session-entry-announcing entry) nil
            ;; Publication completes only after every creation listener returned.
            (session-entry-published entry) t)
      (when (and (session-entry-detach-requested entry)
                 (not (session-entry-appending entry)))
        (funcall (session-entry-detach entry))))))

(defun session-store-flush (store session)
  "Run every `session/flush' listener and report whether any took part.

This is the store's own spelling of the durability checkpoint: the carrier is
captured at ENTER, so a caller comes through here rather than dispatching a raw
parallel event, and there is one owner and one spelling for the scoped-dispatch
invariant to pin.

Every listener runs, and the FIRST failure is signalled once the rest have — a
broken listener cannot starve the ones behind it.  The answer is T when at least
one listener participated, which is what tells a caller that nothing is buffering
apart from the answer being immediate."
  (let* ((entry (%live-entry-for store session))
         (callbacks (%collect-session-callbacks (session-entry-carrier entry)
                                                'session/flush (list session)))
         (failure nil))
    (dolist (callback callbacks)
      (handler-case (funcall callback session)
        (error (condition) (unless failure (setf failure condition)))))
    (when failure (error failure))
    (and callbacks t)))

;;; ---------------------------------------------------------------------------
;;; Reading the store
;;; ---------------------------------------------------------------------------

(defun session-store-get (store id)
  "The live session named ID, or NIL when no live session has that id."
  (let ((entry (%store-entry store id)))
    (and entry (session-entry-session entry))))

(defun session-store-list (store)
  "All live sessions, in creation order, as a fresh list.

Mutating the answer does not affect the store."
  (mapcar (lambda (pair) (session-entry-session (cdr pair)))
          (session-store-entries store)))

;;; ---------------------------------------------------------------------------
;;; Message projections
;;; ---------------------------------------------------------------------------

(defun session-store-message-projections (store)
  "The borrowed message-projection definitions.

A contribution lives until the fiber that registered it unloads.  The answer is
the live PROJECTION-LIST, not a copy: a session created by this store holds the
same cell, so a definition registered or removed later is visible to it."
  (session-store-projections store))

(defun session-store-register-message-projection (store ctx projection)
  "Register one event interpreter for live creation, restore, and fork.

CTX is the registering context, so the contribution is an effect on its fiber and
unloading that plugin withdraws it.  Answers the fiber-owned disposer; disposing
it makes sessions that used the definition refuse further derivation rather than
answer from a cache the definition interpreted.  Signals when another definition
already owns this event type."
  (when (projection-list-find (session-store-projections store)
                              (message-projection-type projection))
    (error 'projection-registered-error
           :type (%type-name (message-projection-type projection))))
  (context-effect
   ctx
   (lambda ()
     (projection-list-add (session-store-projections store) projection)
     (lambda () (projection-list-remove (session-store-projections store) projection)))
   "sessions.registerMessageProjection()"))

;;; ---------------------------------------------------------------------------
;;; Creation
;;; ---------------------------------------------------------------------------

(defun %header-from-meta (id meta)
  "Build the storage header for ID from the caller-supplied META fields.

The store fills the version, the id, and — absent one — the creation time; every
other field is present only when the caller stated it, which is what keeps an
absent field absent in a durable header rather than written as null.

The creation time is read by presence too, because `??' replaces null and
`undefined' and nothing else: an absent time and a stated null both mean now,
while a stated false is carried through for the header validation to refuse,
which is where the original's `meta?.createdAt ?? Date.now()' leaves it.  JSON
null is the symbol `NULL' here, so both tests are written out rather than left to
a value read.

`isSeeded` is the exception: it is always written, as a JSON boolean, because a
header without it is not a header the original accepts.  A meta that states
neither, or states null, means false — which is what the original's
`meta?.isSeeded ?? false` reads — while a meta that states something that is not a
boolean is carried through for the header validation to refuse, exactly where the
original refuses it.  JSON null is the symbol `NULL' here, so it is the identity
test below that answers the original's nullish read."
  (let* ((created-at-stated (%stated-key-p meta :created-at))
         (stated-created-at (getf meta :created-at))
         (header (list :version +session-format-version+
                       :id id
                       :created-at (if (or (not created-at-stated)
                                           (json-null-p stated-created-at))
                                       (cosmokit:now-milliseconds)
                                       stated-created-at)
                       :is-seeded (let ((seeded (getf meta :is-seeded)))
                                    (if (json-null-p seeded) nil seeded)))))
    (dolist (key '(:cwd :parent-session :origin :delegation-depth :agent-preset))
      (when (%stated-key-p meta key)
        (setf header (append header (list key (getf meta key))))))
    header))

(defun session-store-prepare (store &optional id options)
  "Build a session WITHOUT entering it into the store.

ID is the session id; omitted, the store mints `session-<n>'.  OPTIONS is a plist
of `:SEED', `:META', `:INHERITED-EVENT-COUNT', and — for an exclusively owned seed
— `:EVENT-STATE' (:DETACHED or :SHARED-FROZEN), which routes to
SESSION-FROM-RESTORE and adopts the values instead of copying them.

Pairs with ENTER and ANNOUNCE: a caller that owns a composite effect folds the
session lifecycle into that ONE effect, so a fiber unload tears the session and
its agent down as a single ordered chain rather than as racing siblings — which
would remove the publication hooks before the driver's closing events commit.

Signals when a session with ID already exists, when metadata is not a lossless
JSON record with valid scalar fields, or when `meta.cwd' is not an absolute path."
  (let ((session-id (or id
                        (loop for candidate = (format nil "session-~d"
                                                      (incf (session-store-counter store)))
                              unless (%store-entry store candidate)
                                return candidate))))
    (when (%store-entry store session-id)
      (error 'session-exists-error :id session-id))
    (let ((event-state (getf options :event-state))
          (seed (getf options :seed))
          (inherited (getf options :inherited-event-count)))
      (case event-state
        ((:detached :shared-frozen)
         ;; The inherited count is passed through UNCHANGED, including NIL: the
         ;; constructor is what tells a supplied cut from an absent one, and it
         ;; answers 0 for an unseeded header while refusing a seeded one with the
         ;; message that names the missing cut.  Defaulting it here would hide
         ;; that refusal, and validating it here would replace it with a message
         ;; about the offset.
         (session-from-restore session-id
                               seed
                               (getf options :meta)
                               inherited
                               event-state
                               :projections (session-store-projections store)))
        ((nil)
         (session-create session-id
                         :seed seed
                         :seed-supplied-p (%stated-key-p options :seed)
                         :header (%header-from-meta session-id (getf options :meta))
                         :inherited-event-count inherited
                         :inherited-supplied-p (%stated-key-p options
                                                              :inherited-event-count)
                         :projections (session-store-projections store)))
        (otherwise
         (assert-never event-state "SessionStore.prepare event state"))))))

(defun session-store-create (store ctx &optional id options)
  "Create a session owned by CTX's fiber, and answer it live.

CTX is the calling context: the session is owned by its fiber, so disposing that
fiber stops event notification and removes the session from the store, and the
carrier its events route through is built from its scope.  OPTIONS is what
SESSION-STORE-PREPARE takes.

A throwing `session/created' listener rolls the publication back and re-signals;
see the file header for why that rollback is written out here rather than left to
the effect machinery."
  (let ((session (session-store-prepare store id options)))
    (context-effect
     ctx
     (lambda ()
       (let ((detach (session-store-enter store ctx session)))
         (handler-case
             (progn (session-store-announce store session) detach)
           (error (condition)
             (funcall detach)
             (error condition)))))
     "sessions.create()")
    session))

;;; ---------------------------------------------------------------------------
;;; Forking
;;; ---------------------------------------------------------------------------

(defun %fork-seed (session requested-boundary)
  "The stable prefix of SESSION a child inherits.

REQUESTED-BOUNDARY is an inclusive source sequence number; without one the
source's last event is the boundary, and an empty source forks an empty child.
The prefix may end with a between-turn event but must not end inside an open
turn, which is what OPEN-TURN refuses."
  (let* ((events (session-events session 0 nil :decode nil))
         (last-event (and (plusp (length events)) (aref events (1- (length events)))))
         (boundary (or requested-boundary
                        (if last-event
                            (event-seq last-event)
                            (return-from %fork-seed '())))))
    (unless (%safe-integer-p boundary)
      (error 'session-fork-error
             :message (format nil "fork boundary for session ~s must be a non-negative safe integer, got ~a"
                              (session-id session) (%seq-text boundary))
             :code "INVALID_BOUNDARY"))
    (when (>= boundary (session-next-seq session))
      (error 'session-fork-error
             :message (format nil "fork boundary ~d does not exist in session ~s (last seq: ~a)"
                              boundary (session-id session)
                              (if last-event (%seq-text (event-seq last-event)) "none"))
             :code "INVALID_BOUNDARY"))
    (let ((boundary-event (session-at session boundary :decode nil)))
      (unless (and boundary-event (eql (event-seq boundary-event) boundary))
        (error 'session-fork-error
               :message (format nil "fork boundary ~d does not match a contiguous event seq in session ~s"
                                boundary (session-id session))
               :code "INVALID_BOUNDARY")))
    (let* ((slice (session-events session 0 (1+ boundary) :decode nil))
           (last-turn-boundary (find-if (lambda (event)
                                          (member (event-type event)
                                                  '(:turn/start :turn/end)))
                                        slice :from-end t)))
      (when (and last-turn-boundary (eq (event-type last-turn-boundary) :turn/start))
        (error 'session-fork-error
               :message (format nil "fork boundary ~d in session ~s ends inside open turn ~d"
                                boundary (session-id session)
                                (turn-start-event-turn last-turn-boundary))
               :code "OPEN_TURN"))
      slice)))

(defun %resolve-fork-source (store source)
  "The live session SOURCE names, signalling when it is not one.

SOURCE is a session id or a session object.  An object whose id is live on a
DIFFERENT instance is refused rather than resolved by id: forking a stale copy
would copy a log that is not the live one."
  (if (stringp source)
      (let ((session (session-store-get store source)))
        (unless session
          (error 'session-fork-error
                 :message (format nil "session ~s not found" source)
                 :code "SESSION_NOT_FOUND"))
        session)
      (let ((live (session-store-get store (session-id source))))
        (unless live
          (error 'session-fork-error
                 :message (format nil "session ~s not found" (session-id source))
                 :code "SESSION_NOT_FOUND"))
        (unless (eq live source)
          (error 'session-fork-error
                 :message (format nil "session ~s is not the live store instance"
                                  (session-id source))
                 :code "SESSION_NOT_LIVE"))
        source)))

(defun session-store-fork (store ctx source &optional boundary child-session-id)
  "Create a live child session from a stable prefix of a live SOURCE.

CTX is the calling context, on the same terms as SESSION-STORE-CREATE.  SOURCE is
a live session object or its id, and BOUNDARY an inclusive source sequence number
— omitted means the source's current last event, and omitted on an empty source
forks an empty child.  CHILD-SESSION-ID names the child; omitted, the store mints
one.

The child is seeded, inherits the source's working directory, and runs as an
independent session: 0.2.1-rc.3 stopped recording the source as its parent, so a
plain fork is no longer described as a subagent by the consumers that read
`parentSession'.  Its seed is a detached copy, so mutating either side cannot reach
the other."
  (when (and child-session-id (session-store-get store child-session-id))
    (error 'session-fork-error
           :message (format nil "session ~s already exists" child-session-id)
           :code "SESSION_ALREADY_EXISTS"))
  (let* ((live-source (%resolve-fork-source store source))
         (seed (%fork-seed live-source boundary))
         (cwd (session-header-cwd (session-header live-source))))
    (session-store-create
     store ctx child-session-id
     (list :seed seed
           :inherited-event-count (length seed)
           :meta (append (when cwd (list :cwd cwd))
                         (list :is-seeded t))))))
