;;;; continuation-activation.lisp --- process-local Activation ownership
;;;;
;;;; Port of `packages/subagent/subagent/src/continuation-activation.ts'.
;;;; Admission, parent-child residency, serialized delivery, settlement, and
;;;; disposal for continuable subagents.  The continuation manager owns durable
;;;; request orchestration and delegates every mutable residency decision to this
;;;; registry, so delivery and teardown share one child lock and one Activation
;;;; map.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Settlement is event-driven, not a promise loop
;;;;     The original runs `watchSettlement' as a detached async loop that awaits
;;;;     `agent.whenIdle()' and the renewed `poke' promise.  A Common Lisp port has
;;;;     no event loop to await on, so the loop becomes a settle-or-return check:
;;;;     the watcher runs the check once, and returns; the child's own `agent/status'
;;;;     (:idle), `agent/inbox/claimed', and `agent/inbox/discarded' events on its
;;;;     context, plus the explicit wake points (`submit-admitted' after acceptance,
;;;;     the ownership releasers, and `release-ownership'), ask for another check.
;;;;   Reentrant settlement is deferred through the registry
;;;;     The original never re-enters because each await yields.  Here a wake raised
;;;;     from inside a delivery, a disposal, or a settlement check would otherwise
;;;;     recurse into the same decision, so the registry keeps one re-entrancy guard
;;;;     and one re-check queue: a nested request only marks its Activation, and the
;;;;     outermost operation drains the queue after it unwinds.
;;;;   The `poke' promise becomes a boolean and a queue
;;;;     `poke' exists to let a check observe that relevant state changed while it
;;;;     awaited.  There is no await here: the flag
;;;;     `activation-settlement-requested' plus the registry's queue carry the same
;;;;     "re-check me" meaning.
;;;;   The ChildLock is a critical-section marker, not a serializer
;;;;     `ChildLock.run' chains promises, which a synchronous port cannot interleave
;;;;     anyway.  It is kept as the per-child depth counter that marks a critical
;;;;     section, so the delivery and settlement sites that shared it upstream still
;;;;     spell out that they are inside one.
;;;;   Materialization tracking is gone
;;;;     The original tracks in-flight `materializations' so `drain' can await them.
;;;;     Construction here is fully synchronous — `materialize' returns a published
;;;;     Activation, never a promise — so there is nothing to await and no set.
;;;;   `WeakSet' ancestry is a list, `WeakMap' root pools an EQ table
;;;;     Identity membership is `MEMQ' over a list of exact live Agents, and the
;;;;     per-root pool table is keyed by Agent identity with an EQ hash table.
;;;;   `ctx.effect(generator)' is a two-disposer list
;;;;     `context-effect' runs its EXECUTE immediately and unwinds the disposers it
;;;;     returns in reverse registration order, which is what the original's
;;;;     structural-scope-first/drain-second generator buys: the drain runs before
;;;;     the scope is released.
;;;;   `runMaintenance' is synchronous and directly disposes
;;;;     The maintenance task runs inline and calls `dispose-activation … t'; its
;;;;     completion is awaited only to log a teardown failure, as the original logs
;;;;     the awaited `done' rejection.
;;;;   Roots settle through one completion each
;;;;     `Promise.allSettled' becomes `job-completion-await' over the memoized close
;;;;     transaction, whose one settled value carries the single teardown failure;
;;;;     the failures are then joined into one ACTIVATION-TEARDOWN-FAILED-ERROR.
;;;;   Idle is observed, not awaited
;;;;     The port's driver runs a wake to quiescence on the calling thread, so an
;;;;     Activation being torn down is already idle; the original's `await
;;;;     whenIdle()' inside disposal has no counterpart beyond the `AGENT-WHEN-IDLE'
;;;;     guard the settlement check already applies.

(in-package #:eikonal.harness.native.subagent)

;;; ---------------------------------------------------------------------------
;;; Shared capacity
;;; ---------------------------------------------------------------------------

(defun make-activation-pool ()
  "A fresh pool with every capacity slot free."
  (%make-activation-pool))

(defun activation-pool-count (pool)
  "The slots currently reserved in POOL."
  (eikonal.harness.threads:with-recursive-lock ((activation-pool-lock pool))
    (length (activation-pool-slots pool))))

(defstruct (activation-pool (:constructor %make-activation-pool ()))
  "Process-local slots shared through uninterrupted continuable parent links.

SLOTS holds one fresh cons per reserved slot, so releasing a slot is idempotent
and cannot release a slot a different reservation owns.  LOCK guards the slot
list: siblings' runners reserve and release concurrently."
  (slots '())
  (lock (eikonal.harness.threads:make-recursive-lock
         :name "continuable activation pool")
        :read-only t))

(defun activation-pool-reserve (pool capacity)
  "Reserve one slot in POOL under CAPACITY, answering its releaser.

Signals ACTIVATION-LIMIT-REACHED-ERROR when every slot is taken.  The releaser
tolerates an unpublished rollback: releasing twice, or a slot never published, is
a no-op."
  (eikonal.harness.threads:with-recursive-lock ((activation-pool-lock pool))
    (when (>= (length (activation-pool-slots pool)) capacity)
      (error 'activation-limit-reached-error
             :message (format nil
                              "subagent limit reached (active child limit: ~d); wait for an existing child to finish or complete this work with the current agents"
                              capacity)))
    (let ((slot (list nil)))
      (push slot (activation-pool-slots pool))
      (lambda ()
        (eikonal.harness.threads:with-recursive-lock ((activation-pool-lock pool))
          (setf (activation-pool-slots pool)
                (delete slot (activation-pool-slots pool) :test #'eq)))
        nil))))

;;; ---------------------------------------------------------------------------
;;; The per-child critical-section marker
;;; ---------------------------------------------------------------------------

(defstruct (child-lock (:constructor %make-child-lock ()))
  "Serialize each durable child's delivery, release, and disposal.

The original's promise chain serialized one child's operations on the event
loop.  Here the marker records the same critical section around operations that
may now run on different threads, but it deliberately does not exclude them: a
blocking mutex held across delivery or disposal would deadlock against a
settlement requested from the child's own runner while the holder waits for
that runner.  LOCK guards only the depth table itself."
  (depths (make-hash-table :test #'equal))
  (lock (eikonal.harness.threads:make-mutex :name "continuable child-lock")
        :read-only t))

(defun child-lock-run (lock child-id operation)
  "Run OPERATION as one critical section for CHILD-ID."
  (eikonal.harness.threads:with-mutex ((child-lock-lock lock))
    (incf (gethash child-id (child-lock-depths lock) 0)))
  (unwind-protect
       (funcall operation)
    (eikonal.harness.threads:with-mutex ((child-lock-lock lock))
      (let ((remaining (decf (gethash child-id (child-lock-depths lock) 0))))
        (when (<= remaining 0)
          (remhash child-id (child-lock-depths lock)))))))

;;; ---------------------------------------------------------------------------
;;; One residency epoch
;;; ---------------------------------------------------------------------------

(defstruct (activation (:constructor %make-activation
                                    (&key pool release-slot child-id parent-session
                                          provider handle inbox ancestry observer)))
  "One residency epoch for a reconstructed continuable child Agent.

POOL is the capacity shared with every continuable descendant, RELEASE-SLOT its
releaser, CHILD-ID the durable child, PARENT-SESSION the durable direct parent
retained for settlement delivery, PROVIDER the descriptor's recorded provider,
HANDLE the published AgentHandle, INBOX the admission wrapper, ANCESTRY the exact
live Agent ancestry, OBSERVER the epoch's lifecycle observer.

OWNED-CHILDREN holds the durable ids of child Activations this one owns; a
non-empty set blocks settlement.  ANNOUNCED records whether any delivery was ever
accepted.  SETTLEMENT-REQUESTED is the port's stand-in for the renewed `poke'
promise: a boolean saying a watcher must re-check this Activation."
  (pool nil :read-only t)
  (release-slot nil :read-only t)
  (child-id nil :read-only t)
  (parent-session nil :read-only t)
  (provider nil :read-only t)
  (handle nil :read-only t)
  (inbox nil :read-only t)
  (ancestry '() :read-only t)
  (observer nil :read-only t)
  (owned-children '())
  (announced nil)
  (settlement-requested nil))

(defun activation-agent (activation)
  "The live Agent ACTIVATION holds."
  (getf (activation-handle activation) :agent))

(defun activation-closing-p (activation)
  "Whether ACTIVATION's admission has closed."
  (and (subagent-inbox-closing (activation-inbox activation)) t))

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(defstruct (continuable-activation-registry
            (:constructor %make-continuable-activation-registry
                (&key ctx owner-ctx observe-activation max-active-subagents
                      services scope)))
  "Own the complete process-local lifetime of continuable child Activations.

CTX is the service's own context, OWNER-CTX the private structural owner of every
Activation handle, OBSERVE-ACTIVATION builds one epoch's observer,
MAX-ACTIVE-SUBAGENTS is read live so a deployment setting may change, and SERVICES
is the composition's SUBAGENT-SERVICES bundle.  RESIDENT maps a durable child id
to its live Activation; ROOT-POOLS retains a root's pool by Agent identity;
CLOSING-SCOPES records each host root whose teardown began; LOCKS is the shared
per-child marker; BUSY and RECHECK are the settlement re-entrancy guard and its
deferred requests.  STATE-LOCK guards all of that metadata for the agent runner
threads that now materialize, deliver, and settle children concurrently; it is a
leaf lock and never spans an Agent call or a wait."
  (ctx nil :read-only t)
  (owner-ctx nil :read-only t)
  (observe-activation nil :read-only t)
  (max-active-subagents nil :read-only t)
  (services nil :read-only t)
  (scope nil :read-only t)
  (dispose-listener nil)
  (disposed-p nil)
  (resident (make-hash-table :test #'equal))
  (root-pools (make-hash-table :test #'eq))
  (closing-scopes (make-hash-table :test #'eq))
  (locks (%make-child-lock))
  (draining nil)
  (busy nil)
  (recheck '())
  (state-lock (eikonal.harness.threads:make-recursive-lock
               :name "continuable activation registry")
              :read-only t))

(defmacro with-registry-lock ((registry) &body body)
  "Hold REGISTRY's state lock while running BODY.

A leaf critical section: never call an Agent, a listener, or a waiting operation
while it is held."
  `(eikonal.harness.threads:with-recursive-lock
       ((continuable-activation-registry-state-lock ,registry))
     ,@body))

(defun registry-agents (registry)
  "The live agent registry REGISTRY works against, or NIL when unmounted."
  (subagent-services-agents (continuable-activation-registry-services registry)))

(defun registry-sessions (registry)
  "The session store REGISTRY works against, or NIL when unmounted."
  (subagent-services-sessions (continuable-activation-registry-services registry)))

(defun make-continuable-activation-registry
    (ctx services observe-activation max-active-subagents)
  "Build one registry inside CTX, the runtime's registration context.

OBSERVE-ACTIVATION builds the lifecycle observer for one residency epoch,
SERVICES is the composition's SUBAGENT-SERVICES bundle, and MAX-ACTIVE-SUBAGENTS
answers the live capacity.  The private owner scope is retained here and released
by DISPOSE-CONTINUABLE-ACTIVATION-REGISTRY, which drains first: a cleanup effect on
the same scope as the Agent handles would let structural handle disposal bypass
child-first ordering."
  (let* ((scope (host:context-scope ctx))
         (registry (%make-continuable-activation-registry
                    :ctx ctx
                    :owner-ctx (host:fiber-ctx scope)
                    :observe-activation observe-activation
                    :max-active-subagents max-active-subagents
                    :services services
                    :scope scope)))
    ;; Registered after the registry exists: the listener closes over it, and an
    ;; init form cannot see the object being initialized.
    (setf (continuable-activation-registry-dispose-listener registry)
          (host:context-on
           ctx 'agent/disposed
           (lambda (payload)
             (with-registry-lock (registry)
               (remhash (getf payload :agent)
                        (continuable-activation-registry-closing-scopes registry)))
             nil)))
    registry))

(defun dispose-continuable-activation-registry (registry)
  "Close REGISTRY: drain every live Activation, then release the structural scope.

Idempotent, and safe after a partial construction: an already-disposed registry
does nothing.  The listener and the scope are released after the drain so no child
teardown can miss the listener that tracks closing roots."
  (let ((dispose nil))
    (with-registry-lock (registry)
      (unless (continuable-activation-registry-disposed-p registry)
        (setf (continuable-activation-registry-disposed-p registry) t
              dispose t)))
    (when dispose
      (handler-case (drain registry)
        (error (condition)
          (host:logger-warn
           (host:context-logger (continuable-activation-registry-ctx registry)) "~a"
           (format nil "subagent continuations: drain during disposal failed: ~a"
                   (render-thrown condition)))))
      (when (continuable-activation-registry-dispose-listener registry)
        (funcall (continuable-activation-registry-dispose-listener registry)))
      (when (continuable-activation-registry-scope registry)
        (host:fiber-dispose (continuable-activation-registry-scope registry)))))
  (values))

(defun registry-get (registry child-id)
  "The live Activation for durable CHILD-ID, or NIL when not resident."
  (with-registry-lock (registry)
    (gethash child-id (continuable-activation-registry-resident registry))))

;;; ---------------------------------------------------------------------------
;;; Settlement watching
;;; ---------------------------------------------------------------------------

(defun request-settlement (registry activation)
  "Ask ACTIVATION's settlement watcher to re-check residency state.

Marks ACTIVATION, then either runs the settlement drive here or defers it to the
drive already in progress.  The registry-level guard is what keeps a reentrant
wake from re-entering the child's critical section before the current operation
has unwound."
  (let ((drive nil))
    (with-registry-lock (registry)
      (setf (activation-settlement-requested activation) t)
      (pushnew activation (continuable-activation-registry-recheck registry) :test #'eq)
      (unless (continuable-activation-registry-busy registry)
        (setf (continuable-activation-registry-busy registry) t
              drive t)))
    (when drive
      (%settlement-drive registry)))
  nil)

(defun %settlement-drive (registry)
  "Run every pending settlement check, in request order, until none remains.

A check failure is contained and logged: a settlement watcher runs detached from
whatever wake asked for it, so a teardown diagnostic must not replace the delivery
or disposal answer the caller is holding."
  (handler-case
      (loop
        (let ((work '()))
          (with-registry-lock (registry)
            (let ((queue (nreverse (continuable-activation-registry-recheck registry))))
              (setf (continuable-activation-registry-recheck registry) '())
              (when (null queue)
                (setf (continuable-activation-registry-busy registry) nil)
                (return-from %settlement-drive nil))
              (dolist (activation queue)
                (when (activation-settlement-requested activation)
                  (setf (activation-settlement-requested activation) nil)
                  (push activation work)))))
          (dolist (activation (nreverse work))
            (handler-case
                (child-lock-run (continuable-activation-registry-locks registry)
                                (activation-child-id activation)
                                (lambda () (%settlement-attempt registry activation)))
              (error (condition)
                (host:logger-warn
                 (host:context-logger (continuable-activation-registry-ctx registry)) "~a"
                 (format nil "subagent \"~a\" settlement check failed: ~a"
                         (activation-child-id activation) (render-thrown condition))))))))
    (error (condition)
      (with-registry-lock (registry)
        (setf (continuable-activation-registry-busy registry) nil))
      (error condition))))

(defun %settlement-ready-p (registry activation child)
  "Whether ACTIVATION is open, idle, unencumbered, and ready to settle."
  (let ((owned (with-registry-lock (registry)
                 (activation-owned-children activation))))
    (and (not (activation-closing-p activation))
         (agent-when-idle child)
         (not (subagent-inbox-has-pending-p (activation-inbox activation)))
         (null owned))))

(defun %settlement-attempt (registry activation)
  "Classify one Activation and settle it when it is ready.

A closing Activation is done; an Agent still busy, an inbox with pending work, or
an owned child means wait — the events that change any of those ask for another
check, so this returns rather than spinning.  A flush that itself changed the
durable log means retry: the flush and the readiness check run again, which is
the original's `session.seq !== finalSeq' retry — a peer listener may have
written state the flush exists to publish."
  (let ((child (activation-agent activation)))
    (loop
      (unless (%settlement-ready-p registry activation child) (return))
      (let ((final-seq (session-next-seq (agent-session child))))
        (flush-final-state registry activation)
        ;; Re-check after the flush and start the teardown from the child's own
        ;; idle phase.  A change in any observed fact means another operation has
        ;; already asked for the next check; only a flush that grew the log
        ;; retries here, because only it left the durable state unpublishable.
        (cond
          ((not (%settlement-ready-p registry activation child)) (return))
          ((/= (session-next-seq (agent-session child)) final-seq) nil)
          (t (return (%settle-resident registry activation))))))))

(defun %settle-resident (registry activation)
  "Dispose ACTIVATION from its child's idle phase, or defer when it is busy.

The maintenance task runs inline and owns the disposal; its completion is awaited
only to log a teardown failure, the way the original logs the awaited `done'."
  (let ((child (activation-agent activation)))
    (when (agent-when-idle child)
      (agent-run-maintenance
       child
       (lambda (signal)
         (declare (ignore signal))
         (let ((completion (dispose-activation registry activation t)))
           (multiple-value-bind (value error) (job-completion-await completion)
             (declare (ignore value))
             (when error
               (host:logger-warn
                (host:context-logger (continuable-activation-registry-ctx registry)) "~a"
                (format nil "subagent \"~a\" activation teardown failed: ~a"
                        (activation-child-id activation) (render-thrown error)))))))))))

;;; ---------------------------------------------------------------------------
;;; Admission
;;; ---------------------------------------------------------------------------

(defun assert-child-id-available (registry child-id)
  "Reject one child identity already owned by a live Agent or Session."
  (let ((agents (registry-agents registry))
        (sessions (registry-sessions registry)))
    (when (or (and agents (agent-registry-get agents child-id))
              (and sessions (session-store-get sessions child-id)))
      (error 'duplicate-child-error
             :message (format nil "subagent \"~a\" already exists" child-id)))))

(defun live-lineage (registry agent)
  "The exact currently resolvable ancestry from AGENT upward, AGENT first.

The durable parent header names each step and the live registry proves it, so an
ancestor that left the registry ends the walk."
  (let* ((agents (registry-agents registry))
         (lineage (list agent))
         (seen (list (agent-id agent)))
         (parent-session (session-header-parent-session (session-header (agent-session agent)))))
    (loop while (and agents parent-session)
          do (let ((parent (agent-registry-get agents parent-session)))
               (when (or (null parent) (member (agent-id parent) seen :test #'equal))
                 (return))
               (push parent lineage)
               (push (agent-id parent) seen)
               (setf parent-session
                     (session-header-parent-session (session-header (agent-session parent))))))
    (nreverse lineage)))

(defun closing-members (registry root)
  "The retained member list for one exact scoped-teardown ROOT."
  (with-registry-lock (registry)
    (or (gethash root (continuable-activation-registry-closing-scopes registry))
        (setf (gethash root (continuable-activation-registry-closing-scopes registry)) '()))))

(defun %closing-member-add (registry root agent)
  "Record AGENT as a live lineage member observed under teardown ROOT."
  (with-registry-lock (registry)
    (let ((members (closing-members registry root)))
      (unless (member agent members :test #'eq)
        (setf (gethash root (continuable-activation-registry-closing-scopes registry))
              (cons agent members))))))

(defun closing-teardown-for (registry agent)
  "The teardown that closed continuable admission for AGENT's lineage.

Answers `:MANAGER' once the whole registry began draining, the exact root whose
scope closed, or NIL."
  (let ((draining nil)
        (scopes '()))
    (with-registry-lock (registry)
      (setf draining (continuable-activation-registry-draining registry))
      (maphash (lambda (root members) (push (cons root members) scopes))
               (continuable-activation-registry-closing-scopes registry)))
    (if draining
        :manager
        (let ((lineage (live-lineage registry agent)))
          (loop for (root . members) in scopes
                when (or (member agent members :test #'eq)
                         (member root lineage :test #'eq))
                  do (return-from closing-teardown-for root))
          nil))))

(defun assert-admitting (registry agent)
  "Reject new admission once the registry or this exact parent tree began draining."
  (let ((closing (closing-teardown-for registry agent)))
    (when closing
      (error 'draining-error
             :message (if (eq closing :manager)
                          "continuable subagents are draining; the operation was not admitted"
                          (format nil
                                  "continuable subagents below parent \"~a\" are draining; the operation was not admitted"
                                  (agent-id closing)))))))

(defun authorize-lineage (registry parent child-id parent-session)
  "Authorize one operation against the durable direct-parent lineage."
  (let ((agents (registry-agents registry)))
    (unless (and agents (eq (agent-registry-get agents (agent-id parent)) parent))
      (error 'unauthorized-error
             :message (format nil "subagent \"~a\" delivery requires the exact live parent agent"
                              child-id)))
    (unless (equal parent-session (agent-id parent))
      (error 'unauthorized-error
             :message (format nil "subagent \"~a\" belongs to another parent session"
                              child-id)))))

(defun %throw-if-aborted (signal)
  "Stop one operation at its next cancellation checkpoint."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'subagent-cancelled-error :message "the subagent operation was aborted")))

;;; ---------------------------------------------------------------------------
;;; Ownership
;;; ---------------------------------------------------------------------------

(defun hold-ownership (registry parent child-id)
  "Pre-register CHILD-ID in a continuation-managed PARENT's owned set.

Answers the failure-path releaser, which removes only a hold this call added and
leaves ownership in place once a live Activation for the child exists.  A no-op
when PARENT is not itself a resident Activation or adds nothing."
  (let ((parent-activation nil)
        (added nil))
    (with-registry-lock (registry)
      (setf parent-activation (registry-get registry (agent-id parent)))
      (when (and parent-activation
                 (eq (activation-agent parent-activation) parent))
        (when (activation-closing-p parent-activation)
          (error 'activation-closing-error
                 :message (format nil
                                  "subagent parent \"~a\" is being disposed; the child was not established"
                                  (agent-id parent))))
        (unless (member child-id (activation-owned-children parent-activation)
                        :test #'equal)
          (push child-id (activation-owned-children parent-activation))
          (setf added t))))
    (cond
      ((or (null parent-activation)
           (not (eq (activation-agent parent-activation) parent)))
       (lambda () nil))
      ((not added)
       (lambda () nil))
      (t
       (lambda ()
         (block release
           (let ((removed nil))
             (with-registry-lock (registry)
               (let ((live (gethash child-id
                                    (continuable-activation-registry-resident
                                     registry))))
                 ;; A live, still-open Activation owns the edge now; keeping
                 ;; the conservative hold leaves it for the disposal path.
                 (when (and live (not (activation-closing-p live)))
                   (return-from release nil)))
               (when (member child-id (activation-owned-children parent-activation)
                             :test #'equal)
                 (setf (activation-owned-children parent-activation)
                       (delete child-id
                               (activation-owned-children parent-activation)
                               :test #'equal))
                 (setf removed t)))
             (when removed
               (request-settlement registry parent-activation)))
           nil))))))

(defun acquire-ownership (registry parent child-id)
  "Register CHILD-ID in a continuation-managed PARENT's owned set."
  (with-registry-lock (registry)
    (let ((parent-activation (registry-get registry (agent-id parent))))
      (when parent-activation
        (when (activation-closing-p parent-activation)
          (error 'activation-closing-error
                 :message (format nil
                                  "subagent parent \"~a\" is being disposed; the child was not established"
                                  (agent-id parent))))
        (pushnew child-id (activation-owned-children parent-activation) :test #'equal)))))

(defun release-ownership (registry child-id)
  "Remove CHILD-ID from its live owner's set and let that owner re-check settlement."
  (let ((parents '()))
    (with-registry-lock (registry)
      (maphash (lambda (id candidate)
                 (declare (ignore id))
                 (when (member child-id (activation-owned-children candidate)
                               :test #'equal)
                   (setf (activation-owned-children candidate)
                         (delete child-id (activation-owned-children candidate)
                                 :test #'equal))
                   (push candidate parents)))
               (continuable-activation-registry-resident registry)))
    (dolist (candidate (nreverse parents))
      (request-settlement registry candidate)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Interrupt and wake
;;; ---------------------------------------------------------------------------

(defun interrupt (registry target-session-id authority)
  "Interrupt one live continuable child's current turn under AUTHORITY.

AUTHORITY is `(:KIND :USER :PARENT-SESSION-ID id)' or `(:KIND :ANCESTOR :AGENT
agent)'.  An absent or already-closing target is an accepted no-op after the
authority checks."
  (let ((kind (getf authority :kind)))
    (when (eq kind :ancestor)
      (let ((caller (getf authority :agent))
            (agents (registry-agents registry)))
        (unless (and agents (eq (agent-registry-get agents (agent-id caller)) caller))
          (error 'unauthorized-error
                 :message (format nil
                                  "interrupting \"~a\" requires the exact live ancestor agent"
                                  target-session-id)))
        (when (equal (agent-id caller) target-session-id)
          (error 'unauthorized-error
                 :message (format nil "agent \"~a\" cannot interrupt itself" (agent-id caller))))))
    (let ((activation (registry-get registry target-session-id)))
      (when activation
        (if (eq kind :user)
            (unless (equal (session-header-parent-session
                            (session-header (agent-session (activation-agent activation))))
                           (getf authority :parent-session-id))
              (error 'unauthorized-error
                     :message (format nil "subagent \"~a\" belongs to another parent session"
                                      target-session-id)))
            (unless (member (getf authority :agent) (activation-ancestry activation) :test #'eq)
              (error 'unauthorized-error
                     :message (format nil
                                      "subagent \"~a\" is not a live descendant of agent \"~a\""
                                      target-session-id (agent-id (getf authority :agent))))))
        ;; Disposal already stopped the target with a whole-Activation teardown;
        ;; a second cancel would be a redundant signal on a closing handle.
        (unless (activation-closing-p activation)
          (agent-cancel (activation-agent activation)
                        (list :kind (if (eq kind :user) :user :parent))
                        (list :keep-inbox t))))))
  nil)

(defun send-waking (registry parent message delivery)
  "Send MESSAGE through a receiving PARENT's Activation inbox when it has one."
  (let ((parent-activation (registry-get registry (agent-id parent))))
    (if (and parent-activation (eq (activation-agent parent-activation) parent))
        (unwind-protect
             (subagent-inbox-deliver (activation-inbox parent-activation) message delivery)
          (request-settlement registry parent-activation))
        (if (eq delivery :steer)
            (agent-steer parent message)
            (agent-followup parent message)))))

;;; ---------------------------------------------------------------------------
;;; Delivery
;;; ---------------------------------------------------------------------------

(defun set-activation-announced (registry activation value)
  "Record whether ACTIVATION's epoch is announced, under the registry lock."
  (with-registry-lock (registry)
    (setf (activation-announced activation) value)))

(defun submit-admitted (registry activation message delivery parent signal)
  "Cross the final admission cutoff and submit without yielding.

Answers the accepted durable message id."
  (%throw-if-aborted signal)
  (assert-admitting registry parent)
  (authorize-lineage registry parent (activation-child-id activation)
                     (session-header-parent-session
                      (session-header (agent-session (activation-agent activation)))))
  (acquire-ownership registry parent (activation-child-id activation))
  ;; Mark the epoch announced before the delivery crosses into the inbox: the
  ;; synchronous driver runs the turn inside `subagent-inbox-deliver', so a child
  ;; that goes idle and settles there must already be announced when its
  ;; settlement notice is raised.  A caller that awaited the delivery would set
  ;; this after it returned; here the turn would have finished first.
  (set-activation-announced registry activation t)
  (unwind-protect
       (subagent-inbox-deliver (activation-inbox activation) message delivery)
    (request-settlement registry activation))
  (message-id message))

;;; ---------------------------------------------------------------------------
;;; Materialization
;;; ---------------------------------------------------------------------------

(defun root-pool (registry parent)
  "Resolve PARENT's pool once; descendants inherit their resident parent's pool."
  (with-registry-lock (registry)
    (or (gethash parent (continuable-activation-registry-root-pools registry))
        (setf (gethash parent (continuable-activation-registry-root-pools registry))
              (%make-activation-pool)))))

(defun materialize (registry inputs)
  "Create or resume one child Agent and publish its Activation.

INPUTS is `(:CHILD-ID … :PROVIDER … :PARENT … :CREATE … :AGENT-OPTIONS …
:COMPOSITION … :SIGNAL …)'; `:CREATE' is present only for a fresh creation.
Answers the published process-local Activation."
  (let ((parent (getf inputs :parent)))
    (assert-admitting registry parent)
    (%throw-if-aborted (getf inputs :signal))
    (let* ((lineage (live-lineage registry parent))
           (parent-activation (registry-get registry (agent-id parent)))
           (pool (if parent-activation
                     (activation-pool parent-activation)
                     (root-pool registry parent)))
           (release-slot (activation-pool-reserve
                          pool (funcall (continuable-activation-registry-max-active-subagents
                                         registry)))))
      (handler-case
          (materialize-tracked registry inputs lineage pool release-slot)
        (error (condition)
          (funcall release-slot)
          (error condition))))))

(defun materialize-tracked (registry inputs parent-lineage pool release-slot)
  "Perform one materialization through publication or rollback."
  (let* ((child-id (getf inputs :child-id))
         (provider (getf inputs :provider))
         (parent (getf inputs :parent))
         (create (getf inputs :create))
         (signal (getf inputs :signal))
         (agents (registry-agents registry))
         (owner-ctx (continuable-activation-registry-owner-ctx registry)))
    (%throw-if-aborted signal)
    (let* ((setup
            (lambda (child-ctx child)
              ;; Only fresh creation appends the descriptor and delegated policy
              ;; after the inherited marker; a cold resume replays those persisted
              ;; events.
              (when create
                (session-append (agent-session child) :subagent/descriptor
                                (getf create :descriptor))
                (append-delegated-policy-overrides (agent-session child)
                                                   (getf create :delegated-policies)))
              (let ((composition (getf inputs :composition)))
                (apply-child-composition
                 child-ctx parent composition
                 (continuable-activation-registry-services registry))
                ;; Only fresh creation records the explicit preset; a cold resume
                ;; replays the persisted selection.
                (when create (note-explicit-preset child composition)))))
           (observer (funcall (continuable-activation-registry-observe-activation registry)
                              provider child-id parent))
           (handle
            (if (null create)
                (agent-registry-resume
                 agents owner-ctx
                 (list :resume-session-id child-id
                       :parent-agent parent
                       :agent-options (getf inputs :agent-options)
                       :signal signal
                       :setup setup))
                (agent-registry-create
                 agents owner-ctx
                 (append (list :session-id child-id
                               :parent-agent parent
                               :meta (getf create :meta))
                         (when (member :seed create)
                           (list :seed (getf create :seed)))
                         (list :inherited-event-count (getf create :inherited-event-count)
                               :agent-options (getf inputs :agent-options)
                               :signal signal
                               :setup setup))))))
      (let ((activation (%make-activation
                         :pool pool
                         :release-slot release-slot
                         :child-id child-id
                         :parent-session (agent-id parent)
                         :provider provider
                         :handle handle
                         :inbox (make-subagent-inbox (getf handle :agent))
                         :ancestry (cons (getf handle :agent) parent-lineage)
                         :observer observer)))
        (with-registry-lock (registry)
          (setf (gethash child-id (continuable-activation-registry-resident registry))
                activation))
        (handler-case
            (progn
              (%throw-if-aborted signal)
              (assert-admitting registry parent)
              (acquire-ownership registry parent child-id)
              (let ((child-ctx (agent-ctx (getf handle :agent))))
                (host:context-on
                 child-ctx 'agent/inbox/claimed
                 (lambda (payload)
                   (declare (ignore payload))
                   (request-settlement registry activation)))
                (host:context-on
                 child-ctx 'agent/inbox/discarded
                 (lambda (payload)
                   (declare (ignore payload))
                   (request-settlement registry activation)))
                (host:context-on
                 child-ctx 'agent/status
                 (lambda (payload)
                   (when (eq (getf payload :status) :idle)
                     (request-settlement registry activation)))))
              (funcall (activation-observer-start observer) (getf handle :agent))
              ;; HN1.5.5: the child's messages and turn run on its own runner
              ;; thread, so its session and inbox have a single writer and a
              ;; parent can reach it from elsewhere while it works.
              (ensure-agent-runner (getf handle :agent)))
          (error (condition)
            (handler-case (rollback-unpublished registry activation)
              (error () nil))
            (error condition)))
        activation))))

(defun rollback-unpublished (registry activation)
  "Release an Activation whose start edge was not published."
  (subagent-inbox-close
   (activation-inbox activation)
   (lambda ()
     (let ((completion (make-job-completion))
           (child-id (activation-child-id activation))
           (thrown nil))
       (unwind-protect
            (handler-case (funcall (getf (activation-handle activation) :dispose))
              (error (condition) (setf thrown condition)))
         (with-registry-lock (registry)
           (remhash child-id (continuable-activation-registry-resident registry)))
         (funcall (activation-release-slot activation))
         (release-ownership registry child-id))
       (if thrown
           (job-completion-fail completion thrown)
           (job-completion-settle completion nil))
       completion))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(defun dispose-activation (registry activation &optional final-state-flushed)
  "Stop and release ACTIVATION through its memoized close transaction.

Answers the close transaction's completion; a second call answers the first
call's completion rather than starting a second teardown."
  (subagent-inbox-close
   (activation-inbox activation)
   (lambda ()
     (let ((completion (make-job-completion))
           (failure (%finish-disposal registry activation final-state-flushed)))
       (if failure
           (job-completion-fail completion failure)
           (job-completion-settle completion nil))
       completion))))

(defun %completion-error (completion)
  "The rejection of a settled COMPLETION, or NIL."
  (nth-value 1 (job-completion-await completion)))

(defun dispose-roots (registry roots failure-subject)
  "Dispose independent ROOTS and report every branch failure after all settle."
  (let ((reasons '()))
    (dolist (activation roots)
      ;; Per-root containment, which is the original's `Promise.all' over a
      ;; try/catch per branch: a synchronous throw from one root's disposal must
      ;; not abandon its siblings' teardown, and it is reported like any other
      ;; branch failure.
      (handler-case
          (let ((failure (%completion-error (dispose-activation registry activation))))
            (when failure (push failure reasons)))
        (error (condition) (push condition reasons))))
    (when reasons
      (setf reasons (nreverse reasons))
      (error 'activation-teardown-failed-error
             :message (format nil
                              "continuable subagent teardown failed for ~d ~a: ~{~a~^; ~}"
                              (length reasons) failure-subject
                              (mapcar #'render-thrown reasons))))))

(defun %teardown-failure (child-id boundary error)
  "One ACTIVATION-TEARDOWN-FAILED-ERROR naming CHILD-ID, BOUNDARY, and ERROR."
  (make-condition
   'activation-teardown-failed-error
   :message (format nil "subagent \"~a\" ~a: ~a" child-id boundary (render-thrown error))))

(defun %finish-disposal (registry activation final-state-flushed)
  "Propagate stop synchronously, then finish the child-first release.

Answers the single teardown failure, or NIL when every boundary clean."
  (request-settlement registry activation)
  (let ((child-id (activation-child-id activation))
        (child (activation-agent activation))
        (observer (activation-observer activation))
        (failures '()))
    (labels ((record (boundary error)
               (push (%teardown-failure child-id boundary error) failures)))
      (if final-state-flushed
          (handler-case (funcall (activation-observer-capture observer) child)
            (error (condition) (record "activation teardown failed" condition)))
          (progn
            (agent-cancel child (list :kind :parent))
            ;; Child-first release: every owned child settles before this one.
            (let ((children '())
                  (child-failures '()))
              (dolist (id (with-registry-lock (registry)
                            (copy-list (activation-owned-children activation))))
                (let ((owned (registry-get registry id)))
                  (when owned (push owned children))))
              (dolist (owned (nreverse children))
                (let ((error
                       (%completion-error (dispose-activation registry owned))))
                  (when error (push error child-failures))))
              (when child-failures
                (record "child teardown failed"
                        (format nil "~{~a~^; ~}"
                                (mapcar #'render-thrown child-failures)))))
            (handler-case
                (progn
                  (flush-final-state registry activation)
                  (funcall (activation-observer-capture observer) child))
              (error (condition) (record "activation teardown failed" condition)))))
      (handler-case (funcall (getf (activation-handle activation) :dispose))
        (error (condition) (record "activation handle disposal failed" condition))))
    (setf failures (nreverse failures))
    (with-registry-lock (registry)
      (remhash child-id (continuable-activation-registry-resident registry)))
    (funcall (activation-release-slot activation))
    (notify-settlement registry activation
                       (funcall (activation-observer-terminal observer)
                                (if failures (car failures) nil)))
    (release-ownership registry child-id)
    (funcall (activation-observer-settle observer)
             (if failures (car failures) nil))
    (cond
      ((null failures) nil)
      ((null (cdr failures)) (car failures))
      (t (make-condition
          'activation-teardown-failed-error
          :message (format nil
                           "subagent \"~a\" activation teardown failed at ~d boundaries: ~{~a~^; ~}"
                           child-id (length failures) (mapcar #'render-thrown failures)))))))

(defun notify-settlement (registry activation terminal)
  "Tell the durable direct parent how ACTIVATION ended."
  (when (activation-announced activation)
    (handler-case
        (let* ((agents (registry-agents registry))
               (parent (and agents
                            (agent-registry-get agents (activation-parent-session activation)))))
          (when parent
            (let ((message (create-settlement-message (activation-child-id activation) terminal)))
              (if (closing-teardown-for registry parent)
                  (agent-inject parent message)
                  (send-waking registry parent message
                               (if (eq (agent-status parent) :idle) :queue :steer))))))
      (error (condition)
        (host:logger-warn
         (host:context-logger (continuable-activation-registry-ctx registry)) "~a"
         (format nil "subagent \"~a\" settlement notice was not delivered to its parent: ~a"
                 (activation-child-id activation) (render-thrown condition)))))))

(defun flush-final-state (registry activation)
  "Request a best-effort final session flush before closing settlement admission."
  (let ((child (activation-agent activation))
        (sessions (registry-sessions registry)))
    (when sessions
      (handler-case (session-store-flush sessions (agent-session child))
        (error (condition)
          (host:logger-warn
           (host:context-logger (continuable-activation-registry-ctx registry)) "~a"
           (format nil
                   "subagent \"~a\" best-effort final session flush failed; the persisted state may be unavailable or stale on resume: ~a"
                   (activation-child-id activation) (render-thrown condition))))))))

;;; ---------------------------------------------------------------------------
;;; Draining
;;; ---------------------------------------------------------------------------

(defun %owned-child-ids (registry)
  "The union of every resident Activation's owned child ids, as an EQUAL table."
  (with-registry-lock (registry)
    (let ((owned (make-hash-table :test #'equal)))
      (maphash (lambda (id activation)
                 (declare (ignore id))
                 (dolist (child (activation-owned-children activation))
                   (setf (gethash child owned) t)))
               (continuable-activation-registry-resident registry))
      owned)))

(defun drain (registry)
  "Close admission, then dispose the stable live Activation graph child-first."
  (let ((roots '()))
    (with-registry-lock (registry)
      (setf (continuable-activation-registry-draining registry) t)
      (let ((owned (%owned-child-ids registry)))
        (maphash (lambda (id activation)
                   (unless (gethash id owned)
                     (push activation roots)))
                 (continuable-activation-registry-resident registry))))
    (dispose-roots registry (nreverse roots) "activation(s)")))

(defun drain-descendants (registry parents)
  "Stop only the continuable descendants of exact live host-owned PARENTS."
  (let ((agents (registry-agents registry))
        (roots '()))
    (dolist (parent parents)
      (when (and agents (eq (agent-registry-get agents (agent-id parent)) parent))
        (pushnew parent roots :test #'eq)))
    (when roots
      (dolist (root roots)
        (%closing-member-add registry root root))
      (let ((targets '())
            (all-resident '()))
        (with-registry-lock (registry)
          (maphash (lambda (id activation) (declare (ignore id)) (push activation all-resident))
                   (continuable-activation-registry-resident registry)))
        (dolist (activation (nreverse all-resident))
          (let* ((agent (activation-agent activation))
                 (lineage (live-lineage registry agent))
                 (owners (loop for root in roots
                               when (and (not (eq agent root))
                                         (member root (activation-ancestry activation)
                                                 :test #'eq))
                                 collect root)))
            (when owners
              (push activation targets)
              (dolist (owner owners)
                (%closing-member-add registry owner agent)
                (dolist (lineage-agent lineage)
                  (%closing-member-add registry owner lineage-agent))))))
        (setf targets (nreverse targets))
        ;; Every target is disposed through DISPOSE-ROOTS, which collects each
        ;; branch's completion failure into one typed aggregate.  The old
        ;; pre-dispose loop swallowed non-root teardown failures; disposal is
        ;; memoized, so listing every target here is safe and reports all of them.
        (dispose-roots registry targets "scoped activation(s)")))))

(defun drain-children (registry parent child-ids)
  "Release selected resident direct children of one exact live PARENT."
  (let ((agents (registry-agents registry)))
    (unless (and agents (eq (agent-registry-get agents (agent-id parent)) parent))
      (error 'unauthorized-error
             :message "selected child teardown requires the exact live parent agent")))
  (let ((targets '())
        (seen (make-hash-table :test #'equal)))
    (dolist (child-id child-ids)
      (unless (gethash child-id seen)
        (setf (gethash child-id seen) t)
        (let ((activation (registry-get registry child-id)))
          (when activation
            (unless (and (equal (activation-parent-session activation) (agent-id parent))
                         (member parent (activation-ancestry activation) :test #'eq))
              (error 'unauthorized-error
                     :message (format nil
                                      "subagent \"~a\" is not a direct child of agent \"~a\""
                                      child-id (agent-id parent))))
            (push activation targets)))))
    (setf targets (nreverse targets))
    ;; DISPOSE-ROOTS already disposes every target and raises one typed aggregate;
    ;; the swallowed pre-dispose loop that used to sit here hid the failures of
    ;; targets that were not roots.
    (dispose-roots registry targets "selected activation(s)")))
