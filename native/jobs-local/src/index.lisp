;;;; index.lisp --- the process-local background-job registry, as a native service
;;;;
;;;; Port of `jobs/jobs-local/src/index.ts'.  LOCAL-JOB-REGISTRY is the provider
;;;; of the `jobs' capability: it keeps every record in memory and hands out fresh
;;;; snapshots, never live state.
;;;
;;;; Registrations outlive producer and controller fibers.  Agent or service
;;;; disposal cancels live work and awaits compliant producers; a throwing
;;;; teardown cancel force-fails only the record and reports a possible orphan.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   The class is a native service, not a `cordis:defservice'
;;;;     It subclasses EIKONAL.HARNESS.NATIVE.JOBS:JOB-REGISTRY, the seam's plain
;;;;     DEFINE-SERVICE class, so it inherits the seam's ACTIVATE/DEACTIVATE
;;;;     protocol and the seam's legacy-protocol bridge without any class being a
;;;;     `cordis:service' (the adapter's provide would otherwise activate it a
;;;;     second time).  The automatic constructor name is kept explicit as
;;;;     MAKE-LOCAL-JOB-REGISTRY.
;;;;   The configuration, the agent registry, and the warning sink are
;;;;     constructor arguments
;;;;     The row's configuration is `:CONFIGURATION' (`:CONFIG' is accepted too,
;;;;     so the tree's existing hosted rule needs only the class and package
;;;;     renamed).  INITIALIZE-INSTANCE runs RESOLVE-CONFIGURATION once and the
;;;;     admission reads use the instance's own slot.  The agent registry a live
;;;;     owner is validated against and the host warning sink are injected for
;;;;     the same reason; no body resolves a service through `cordis:context-get'
;;;;     and no body reads `cordis:service-config'.
;;;;   The service teardown effect is DEACTIVATE
;;;;     The source installs an effect in INITIALIZE-INSTANCE so unloading the
;;;;     fiber drains the registry.  A native service is stopped by its context,
;;;;     so DEACTIVATE performs the same drain and then lets the seam run its own
;;;;     disposers.
;;;;   `ctx.effect' and `ctx.logger' are explicit calls
;;;;     The original reaches these through a traceable proxy that rebinds
;;;;     `this.ctx' to the caller; here the service's own context is an explicit
;;;;     argument to the registration entries, and warnings go through the
;;;;     injected sink.
;;;;   The three registration entries take the registering context
;;;;     `onJobDone', `onJobsChanged', and `attachController' file into `this.ctx'
;;;;     upstream; the port passes CTX explicitly, the convention
;;;;     EIKONAL.HARNESS.CORE.TOOLS follows.  See the seam's header.
;;;;   `hooks.done.then(...)' is a completion subscription
;;;;     A producer's `done' is a JOB-COMPLETION (see
;;;;     EIKONAL.HARNESS.NATIVE.JOBS's COMPLETION unit), so the settlement
;;;;     continuation is JOB-COMPLETION-LISTEN.  It runs on whichever thread
;;;;     settles the producer, which for a background process is its watcher
;;;;     thread — the port's answer for `then''s microtask.
;;;;   A record keeps its insertion order explicitly
;;;;     `Map' promises insertion order and LIST answers in it, which several
;;;;     cases pin.  A Common Lisp hash table has no order, so the registry keeps
;;;;     the id list beside the table, as EIKONAL.HARNESS.CORE.AGENT does for the
;;;;     same reason.
;;;;   `wait' blocks, and its abort race is decided by whichever runs first
;;;;     The original's `await Promise.race' is gone: JOB-REGISTRY-WAIT blocks on
;;;;     the job's release completion until settlement, its bound, or the
;;;;     caller's abort, and the three are the three settles of one completion.
;;;;   The mutable tables are not synchronized
;;;;     LOG.MD §4.4 records the standing stance: container hash tables are
;;;;     lock-free and concurrent use serializes itself.  A producer settling from
;;;;     its watcher thread therefore reaches the store from that thread; the
;;;;     completion primitive is the one lock-bearing part.

(in-package #:eikonal.harness.native.jobs-local)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +task-wait-timeout+ "TASK_WAIT_TIMEOUT"
  :test #'equalp
  :documentation "Timeout code that distinguishes a bounded wait from caller cancellation.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defun %default-warn (control &rest arguments)
  "Report CONTROL and ARGUMENTS to `*ERROR-OUTPUT*' when no sink was injected.

The composition normally passes the host's logger; a programmatic construction
with no sink still leaves a contained listener or teardown failure observable
instead of discarding it."
  (apply #'format *error-output* control arguments)
  (values))

(defun %warn (registry control &rest arguments)
  "Report CONTROL and ARGUMENTS through REGISTRY's warning sink."
  (apply (local-job-registry-warn registry) control arguments))

;;; ---------------------------------------------------------------------------
;;; One tracked record and one scope layer
;;; ---------------------------------------------------------------------------

(defparameter +default-output-ring-bytes+ (* 256 1024)
  "Default live ring retention per job, in UTF-8 bytes (Claude Code's own).")

(defparameter +no-peeked-output+ (make-symbol "NO-PEEKED-OUTPUT")
  "Sentinel for `no unread output has been peeked yet'.

A string — including the empty string — is a real peek result, so the absence of one
needs its own value rather than NIL.")

(defstruct (tracked-job
            (:constructor make-tracked-job
                (&key id kind label output-limit-bytes owner cancel read-output ring
                      tool-call status detail output pending-output
                      started-at finished-at reported
                      settled waiters wait-resolvers)))
  "The registry's mutable per-job record, never handed out (see %SNAPSHOT).

SETTLED is the completion the registry settles once the terminal snapshot is
recorded and listeners notified; WAIT-RESOLVERS holds one release thunk per live
wait, called by the first effective settlement."
  id kind label output-limit-bytes owner cancel read-output
  ;; RING is the bounded output buffer a producer appends to through
  ;; JOB-REGISTRY-APPEND-OUTPUT; a job with a read hook keeps its own stream and
  ;; needs none.
  (ring (make-output-ring))
  tool-call
  status detail output progress
  ;; PENDING-OUTPUT is the unread delta a PEEK drained but no reader has claimed.
  ;; A tool read takes it first; the completion notice claims it when it inlines.
  (pending-output +no-peeked-output+)
  started-at finished-at reported settled waiters wait-resolvers)

(defstruct (job-layer (:constructor make-job-layer ()))
  "One scope's contributions: the job controllers attached from it and the
completion and change listeners registered there.

Both tables are anonymous because a contribution is identified by its own
disposer, never by a name a second registrant could shadow."
  (controllers (make-anonymous-entries))
  (listeners (make-anonymous-entries))
  (changed (make-anonymous-entries)))

(defmethod layer-empty-p ((layer job-layer))
  "Whether LAYER holds nothing a scope could still contribute."
  (and (anonymous-entries-empty-p (job-layer-controllers layer))
       (anonymous-entries-empty-p (job-layer-listeners layer))
       (anonymous-entries-empty-p (job-layer-changed layer))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defclass local-job-registry (job-registry)
  ((configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor local-job-registry-configuration)
   (agents :initarg :agents :initform nil
           :reader local-job-registry-agents)
   (warn :initarg :warn :initform #'%default-warn
         :reader local-job-registry-warn)
   (store :initform (make-hash-table :test #'equal) :accessor %store)
   (order :initform '() :accessor %order)
   (counters :initform (make-hash-table :test #'equal) :accessor %counters)
   (layers :initform nil :accessor %layers)
   (listeners-closed :initform nil :accessor %listeners-closed)
   (owner-cleanups :initform (make-hash-table :test #'eq) :accessor %owner-cleanups))
  (:default-initargs :name :local-job-registry :dependencies '())
  (:documentation
   "The in-memory `jobs' registry as a native service.

It subclasses the seam's JOB-REGISTRY, so the seam's legacy-generic bridge serves
a caller that still spells the legacy package, and the compat adapter provides the
instance under +JOBS-SERVICE-NAME+ without either side being a `cordis:service'.
See the Service Definition contract in EIKONAL.HARNESS.NATIVE.JOBS for the
ownership, isolation, and lifecycle semantics this implementation honors.

CONFIGURATION is the row's configuration plist (`:ID-MODE' and
`:MAX-CONCURRENT-JOBS-PER-OWNER'), validated once at construction.  AGENTS is the
agent registry an owned registration is validated against, and WARN is the host's
warning sink, a function of `(CONTROL &REST ARGUMENTS)'.  The scope layer store
files a controller or a listener into the scope that registered it, so both
START's gate and completion delivery are owner-relative rather than process-wide:
one preset's job controls do not hold START open for an agent whose own
composition loads none, and one settlement does not reach every preset's notice
listener."))

(defun make-local-job-registry (&rest initargs)
  "Construct the native process-local job registry from INITARGS.

The counterpart of the constructor every other native service exports.  A
composition states the row's configuration in INITARGS (`:CONFIGURATION' or
`:CONFIG'), injects the agent registry as `:AGENTS' and, when it needs a distinct
key, states an explicit `:NAME'."
  (apply #'make-instance 'local-job-registry initargs))

(defmethod initialize-instance :after ((registry local-job-registry)
                                       &key &allow-other-keys)
  "Resolve the row's configuration and build the layer store.

The source's plugin channel applied the schema defaults before the service
existed; a native service has no channel, so construction is where the schema
runs: an unusable admission limit signals before the object can be mounted, and
every entry point afterwards reads one resolved plist.  Layers make the
registry's two reads owner-relative.  Nothing derives a cache from a layer, so
the change notification is a no-op."
  (setf (local-job-registry-configuration registry)
        (resolve-configuration (local-job-registry-configuration registry))
        (%layers registry)
        (make-scoped-layers
         (lambda (scope)
           (declare (ignore scope))
           (make-job-layer))
         (lambda () nil)))
  nil)

(defun id-mode-of (registry)
  "The resolved id scheme REGISTRY was configured with."
  (jobs-local-config-id-mode
   (make-jobs-local-config (local-job-registry-configuration registry))))

(defun max-concurrent-jobs-per-owner (registry)
  "The resolved per-owner active-job limit REGISTRY was configured with."
  (jobs-local-config-max-concurrent-jobs-per-owner
   (make-jobs-local-config (local-job-registry-configuration registry))))

;;; ---------------------------------------------------------------------------
;;; Reading the store
;;; ---------------------------------------------------------------------------

(defun %now-ms ()
  "The current epoch time in milliseconds, the original's `Date.now()'."
  (cosmokit:now-milliseconds))

(defun %jobs-in-order (registry)
  "Every live record of REGISTRY, in registration order."
  (loop for id in (%order registry)
        for job = (gethash id (%store registry))
        when job collect job))

(defun %expect (registry id)
  "The live record ID names, or a refusal."
  (or (gethash id (%store registry))
      (error 'unknown-job-error :id id)))

(defun %owner-id (owner)
  "OWNER's session id, or NIL without an owner."
  (and owner (agent-id owner)))

(defun %assert-access (job caller)
  "Refuse CALLER when JOB belongs to another session.

An unowned job is open, and a no-agent caller can never match an owned one."
  (let ((owner (tracked-job-owner job)))
    (when (and owner (not (equal (%owner-id owner) (%owner-id caller))))
      (error 'job-foreign-access-error :id (tracked-job-id job)))))

(defun %snapshot (job)
  "Project a fresh read-only snapshot from the mutable record."
  (append (list :id (tracked-job-id job)
                :kind (tracked-job-kind job)
                :label (tracked-job-label job))
          (when (tracked-job-output-limit-bytes job)
            (list :output-limit-bytes (tracked-job-output-limit-bytes job)))
          (when (tracked-job-owner job)
            (list :owner-session (%owner-id (tracked-job-owner job))))
          (list :status (tracked-job-status job))
          (when (tracked-job-detail job)
            (list :detail (tracked-job-detail job)))
          (when (tracked-job-progress job)
            (list :progress (tracked-job-progress job)))
          (list :started-at (tracked-job-started-at job))
          (when (tracked-job-finished-at job)
            (list :finished-at (tracked-job-finished-at job)))
          (list :reported (tracked-job-reported job))))

(defun local-job-registry-wait-resolver-count (registry id)
  "How many live wait resolvers ID's record retains.

The one internal fact a case pins about bounded retention; upstream reads the
record's own `waitResolvers.size'."
  (length (tracked-job-wait-resolvers (%expect registry id))))

;;; ---------------------------------------------------------------------------
;;; Owner-relative resolution
;;; ---------------------------------------------------------------------------

(defun %owner-scope (owner)
  "The scope the owners' chain is walked from, or NIL for unowned work."
  (and owner (scope-of (agent-ctx owner))))

(defun %serves-owner-p (registry owner)
  "Whether an attached controller can collect and stop OWNER's work.

The global layer holds every controller attached from an unscoped context — a host
composition's own controls — and therefore serves every owner; a scoped controller
serves exactly the agents composed under it."
  (let ((layers (%layers registry)))
    (or (not (anonymous-entries-empty-p
              (job-layer-controllers (scoped-layers-global layers))))
        (some (lambda (layer)
                (not (anonymous-entries-empty-p (job-layer-controllers layer))))
              (scoped-layers-chain-layers layers (%owner-scope owner))))))

(defun %active-job-count (registry owner)
  "Count authoritative active records for one exact owner or the unowned bucket."
  (loop for job in (%jobs-in-order registry)
        count (and (eq (tracked-job-owner job) owner)
                   (member (tracked-job-status job) '(:running :stopping)))))

(defun %listeners-for (registry owner)
  "The completion listeners that own OWNER's notices, in delivery order.

The global layer first, then each scoped layer along the owner's chain; a listener
outside that chain belongs to another composition and must not deliver."
  (append (anonymous-entries-values
           (job-layer-listeners (scoped-layers-global (%layers registry))))
          (loop for layer in (scoped-layers-chain-layers (%layers registry)
                                                         (%owner-scope owner))
                append (anonymous-entries-values (job-layer-listeners layer)))))

(defun %changed-for (registry owner)
  "The change observers that own OWNER's updates, resolved like %LISTENERS-FOR."
  (append (anonymous-entries-values
           (job-layer-changed (scoped-layers-global (%layers registry))))
          (loop for layer in (scoped-layers-chain-layers (%layers registry)
                                                         (%owner-scope owner))
                append (anonymous-entries-values (job-layer-changed layer)))))

(defun %notify-changed (registry owner)
  "Announce that OWNER's visible set changed, containing each observer."
  (dolist (listener (%changed-for registry owner))
    (handler-case (funcall listener owner)
      (error (condition)
        (%warn registry "jobs: onJobsChanged listener threw: ~a" condition)))))

;;; ---------------------------------------------------------------------------
;;; Settlement
;;; ---------------------------------------------------------------------------

(defun %append-job-record (registry job type data)
  "Append one durable job record for JOB, ignoring a job that has no session.

A job without an owner has no session to record it in; its lifecycle is only the
in-memory registry's.

A failed record is logged and swallowed: recording runs in the middle of
settlement, before the wait resolvers are released, so letting it propagate would
leave a finished job unanswered and the caller waiting until its own timeout.  The
lifecycle facts the registry needs are already in memory at this point — a durable
copy that could not be written is a warning, not a reason to strand work.  (The
original wraps the same append in a try/catch for the same reason.)"
  (let ((owner (tracked-job-owner job)))
    (when owner
      (let ((session (agent-session owner)))
        (when session
          (handler-case (session-append session type data)
            (error (condition)
              (%warn registry
                     "jobs: failed to record ~(~a~) for ~a: ~a"
                     type (tracked-job-id job) condition))))))))

(defun %settle (registry job outcome)
  "Record the first terminal OUTCOME, release waiters, then announce completion.

First-wins preserves a teardown force-failure against a late producer settlement.
Pending waits mark the job reported before listeners run.  Completion is announced
last because a reporter may open a model turn synchronously: every other observer
of this settlement must already have seen the committed record."
  (unless (job-terminal-status-p (tracked-job-status job))
    (setf (tracked-job-status job) (job-outcome-status outcome)
          (tracked-job-detail job) (job-outcome-detail outcome)
          (tracked-job-output job) (job-outcome-output outcome)
          (tracked-job-finished-at job) (%now-ms))
    (when (plusp (tracked-job-waiters job))
      (setf (tracked-job-reported job) t))
    ;; Settlement clears the live progress line; the terminal reason travels in
    ;; the outcome's detail.
    (setf (tracked-job-progress job) nil)
    (%append-job-record registry job :job/settled
                        (list :job-id (tracked-job-id job)
                              :owner (and (tracked-job-owner job)
                                          (agent-id (tracked-job-owner job)))
                              :kind (tracked-job-kind job)
                              :label (tracked-job-label job)
                              :started-at (tracked-job-started-at job)
                              :finished-at (tracked-job-finished-at job)
                              :status (job-outcome-status outcome)
                              :cause (or (getf outcome :cause) :producer)
                              :producer-reported (getf outcome :producer-reported)
                              :detail (job-outcome-detail outcome)
                              :tool-call (tracked-job-tool-call job)))
    (let ((snapshot (%snapshot job))
          (resolvers (reverse (tracked-job-wait-resolvers job))))
      (setf (tracked-job-wait-resolvers job) '())
      ;; Released before the announcement, so a same-tick abort cannot suppress a
      ;; notice for a wait the settlement already owed.
      (dolist (resolve resolvers) (funcall resolve))
      (job-completion-settle (tracked-job-settled job) t)
      (%notify-changed registry (tracked-job-owner job))
      (unless (%listeners-closed registry)
        (dolist (listener (%listeners-for registry (tracked-job-owner job)))
          (handler-case (funcall listener snapshot (tracked-job-owner job))
            (error (condition)
              (%warn registry
                     "jobs: onJobDone listener threw for ~a: ~a"
                     (tracked-job-id job) condition)))))))
  nil)

(defun %cancel-for-teardown (registry jobs reason)
  "Cancel JOBS during teardown with per-job containment.

A throwing cancel force-fails the record and reports a possible orphan; a cancel
that returns without settling remains indistinguishable from a slow stop and may
stall."
  (dolist (job jobs)
    (unless (job-terminal-status-p (tracked-job-status job))
      ;; Teardown cancellation is a kill without a caller, so it claims the
      ;; terminal report the same way KILL does, decided BEFORE the producer runs.
      (setf (tracked-job-reported job) t)
      (handler-case
          (progn
            (funcall (tracked-job-cancel job) reason)
            ;; Teardown reaches settlement only after the producer releases, which a
            ;; slow stop can defer; announcing the transition here keeps an observer
            ;; from showing `running' for that whole window.
            (setf (tracked-job-status job) :stopping)
            (%notify-changed registry (tracked-job-owner job)))
        (error (condition)
          (let ((detail (format nil "cancel threw during teardown; work may be orphaned: ~a"
                                condition)))
            (%warn registry
                   "jobs: cancel of ~a threw during teardown; job record forced failed and work may be orphaned: ~a"
                   (tracked-job-id job) condition)
            (%settle registry job (list :status :failed :detail detail))))))))

(defun %dispose-owned (registry owner)
  "Cancel, await terminal records, and drop every job owned by one exact agent."

  (let ((owned (remove-if-not (lambda (job) (eq (tracked-job-owner job) owner))
                              (%jobs-in-order registry))))
    (%cancel-for-teardown registry owned "owner disposed")
    (dolist (job owned) (job-completion-await (tracked-job-settled job)))
    (dolist (job owned)
      (remhash (tracked-job-id job) (%store registry))
      (setf (%order registry) (remove (tracked-job-id job) (%order registry)
                                      :test #'equal)))
    ;; Removal is the one visible-set change no per-job record carries.
    (when owned (%notify-changed registry owner))))

(defun %dispose-all (registry)
  "Close listeners, cancel live jobs, await settlement, and detach owner effects.

Throwing cancels are force-failed to avoid teardown deadlock."
  ;; The flag is the whole guard: each layer entry's undo belongs to the fiber that
  ;; registered it, so this service may not drop them on its own way out.
  (setf (%listeners-closed registry) t)
  (let ((all (%jobs-in-order registry)))
    (%cancel-for-teardown registry all "jobs service disposed")
    (dolist (job all) (job-completion-await (tracked-job-settled job)))
    ;; Distinct owners whose records just disappeared, in first-seen order.
    (let ((emptied '()))
      (dolist (job all)
        (let ((owner (tracked-job-owner job)))
          (unless (member owner emptied :test #'eq)
            (setf emptied (append emptied (list owner))))))
      (setf (%store registry) (make-hash-table :test #'equal)
            (%order registry) '())
      (dolist (owner emptied) (%notify-changed registry owner)))
    ;; Detach cross-fiber owner effects after the shared store is quiescent.
    (let ((cleanups (loop for cleanup being the hash-values of (%owner-cleanups registry)
                          collect cleanup)))
      (clrhash (%owner-cleanups registry))
      (dolist (cleanup cleanups) (funcall cleanup))))
  nil)

(defmethod deactivate ((registry local-job-registry))
  "Drain the registry, then let the seam run every disposer it owns.

This is the source's `jobs teardown' effect: listeners close, live work is
cancelled and awaited, and owner cleanups attached to still-live agent scopes are
detached.  Safe after a partial ACTIVATE — the store starts empty and the layer
store is built by construction — so the context can use it to roll a failed start
back."
  (%dispose-all registry)
  (call-next-method))

;;; ---------------------------------------------------------------------------
;;; start
;;; ---------------------------------------------------------------------------

(defun %ensure-owner-cleanup (registry owner)
  "Attach one awaited cleanup through the exact owner's scope.

Fails when no agent registry was injected or the owner is not its currently
registered instance."
  (let ((agents (local-job-registry-agents registry)))
    (unless agents
      (error 'missing-agent-registry-error))
    (unless (eq (agent-registry-get agents (agent-id owner)) owner)
      (error 'stale-job-owner-error :id (agent-id owner)))
    (unless (gethash owner (%owner-cleanups registry))
      ;; Record only after attach succeeds; a disposing scope rejects new effects.
      (let ((detach (cordis:context-effect
                     (agent-ctx owner)
                     (lambda ()
                       (lambda ()
                         (remhash owner (%owner-cleanups registry))
                         (%dispose-owned registry owner)))
                     "jobs.ownerCleanup()")))
        (setf (gethash owner (%owner-cleanups registry)) detach)))))

(defun next-job-id (registry kind)
  "Mint one job id in REGISTRY's configured scheme.

`random' answers `<kind>-<16 lowercase hex>' from a fresh UUID, which is the
original's `randomUUID().replaceAll(\"-\", \"\").slice(0, 16)'.  `sequential' answers
the per-kind counter this port used before that shape, for fixtures that name ids."
  (if (equal (id-mode-of registry) "sequential")
      (let ((count (1+ (or (gethash kind (%counters registry)) 0))))
        (setf (gethash kind (%counters registry)) count)
        (format nil "~a-~d" kind count))
      (format nil "~a-~a" kind
              (subseq (remove #\- (random-uuid)) 0 16))))

(defmethod job-registry-update-progress ((registry local-job-registry) id line)
  "Replace the live progress line of ID's job, or clear it with NIL.  Answers LINE."
  (let ((job (%expect registry id)))
    (unless (job-terminal-status-p (tracked-job-status job))
      (setf (tracked-job-progress job) line))
    line))

(defmethod job-registry-start ((registry local-job-registry) spec)
  "Preflight access, validation, owner cleanup, and admission, then register."
  (let ((owner (job-start-owner spec)))
    (unless (%serves-owner-p registry owner)
      (error 'no-job-controller-error))
    (let ((kind (job-start-kind spec))
          (label (job-start-label spec))
          (limit (job-start-output-limit-bytes spec)))
      (when (or (not (stringp kind)) (zerop (length kind)))
        (error 'empty-job-kind-error))
      (when (or (not (stringp label)) (zerop (length label)))
        (error 'empty-job-label-error))
      (when limit
        (unless (and (integerp limit) (plusp limit) (<= limit +max-safe-integer+))
          (error 'invalid-output-limit-error :value limit)))
      (when owner (%ensure-owner-cleanup registry owner))
      (when (>= (%active-job-count registry owner)
                (max-concurrent-jobs-per-owner registry))
        (error 'job-limit-error :limit (max-concurrent-jobs-per-owner registry)))
      (let* ((id (next-job-id registry kind))
             ;; The starter receives the job's producer face, as the original's
             ;; `run(job)' does.  A producer declared with no parameter still works:
             ;; the call is retried without the handle when the arity says so.
             (handle (list :id id
                           :append (lambda (text &key channel gap-before)
                                     (job-registry-append-output
                                      registry id text
                                      :channel channel :gap-before gap-before))
                           :update-progress (lambda (line)
                                              (job-registry-update-progress registry id line))))
             (run (job-start-run spec))
             ;; A producer opts in to the handle: a starter that keeps its old
             ;; no-parameter shape is called without one.
             (hooks (if (job-start-handle-p spec)
                        (funcall run handle)
                        (funcall run)))
             (tool-call (job-start-tool-call spec)))
        (let ((job (make-tracked-job
                    :id id
                    :kind kind
                    :label label
                    :output-limit-bytes limit
                    :owner owner
                    :cancel (job-hooks-cancel hooks)
                    :read-output (job-hooks-read-output hooks)
                    :tool-call tool-call
                    :status :running
                    :started-at (%now-ms)
                    :reported nil
                    :settled (make-job-completion)
                    :waiters 0
                    :wait-resolvers '())))
          (setf (gethash id (%store registry)) job
                (%order registry) (append (%order registry) (list id)))
          ;; The durable registration record: the identity, original owner, kind,
          ;; label, registration time, and the tool call that started it.
          (%append-job-record registry job :job/registered
                              (list :job-id id
                                    :owner (and owner (agent-id owner))
                                    :kind kind
                                    :label label
                                    :started-at (tracked-job-started-at job)
                                    :tool-call tool-call))
          ;; Contain a producer contract violation (`done' rejected) so cleanup and
          ;; waiters cannot hang.
          (job-completion-listen
           (job-hooks-done hooks)
           (lambda (outcome error)
             (if error
                 (progn
                   (%warn registry
                          "jobs: job ~a producer done promise rejected (producer contract violation): ~a"
                          id error)
                   (%settle registry job (list :status :failed
                                               :detail (princ-to-string error))))
                 (%settle registry job outcome))))
          ;; Registration is complete and cannot fail from here, so the visible set
          ;; has genuinely changed.
          (%notify-changed registry owner)
          id)))))

;;; ---------------------------------------------------------------------------
;;; list / get / read / kill
;;; ---------------------------------------------------------------------------

(defmethod job-registry-list ((registry local-job-registry) &optional caller)
  "List caller-owned and unowned jobs in registration order."
  (let ((session (%owner-id caller)))
    (loop for job in (%jobs-in-order registry)
          when (or (null (tracked-job-owner job))
                   (equal (%owner-id (tracked-job-owner job)) session))
            collect (%snapshot job))))

(defmethod job-registry-get ((registry local-job-registry) id &optional caller)
  "Answer a fresh snapshot of ID without changing its read cursor or report state."
  (let ((job (%expect registry id)))
    (%assert-access job caller)
    (%snapshot job)))

(defmethod job-registry-append-output ((registry local-job-registry) id text
                                       &key channel gap-before)
  "Append TEXT to ID's bounded output ring, answering whether it changed anything.

The ring's cap is the job's own output limit.  A job that reads through its
producer's cursor still keeps a ring, which is what a caller with no cursor reads."
  (let* ((job (%expect registry id))
         (cap (or (tracked-job-output-limit-bytes job)
                  +default-output-ring-bytes+)))
    (ring-append (tracked-job-ring job) text cap
                 :channel channel :gap-before gap-before)))

(defmethod job-registry-read-output ((registry local-job-registry) id &optional (from 0))
  "Read ID's retained output from byte offset FROM, without consuming it.

Answers the ring's read: the chunks, the next offset, and whether earlier bytes
were evicted."
  (let ((job (%expect registry id)))
    (ring-read-from (tracked-job-ring job) from)))

(defmethod job-registry-peek-output ((registry local-job-registry) id &optional caller)
  "Read ID's unread output without claiming it.

The first peek drains the producer's delta and parks it on the job, so a later
PEEK sees the same text and a later READ claims it exactly once.  A final-output job
answers its outcome instead, which is idempotent by contract.

Answers the unread text, or the empty string for a live job that has produced none."
  (let* ((job (%expect registry id))
         (peeked (tracked-job-pending-output job)))
    (%assert-access job caller)
    (cond
      ((not (eq peeked +no-peeked-output+)) peeked)
      ;; A live stream job has a delta that the peek consumes, so it is parked for
      ;; the reader that follows.  A live final-output job has produced nothing
      ;; yet, and caching that "nothing" would hide the outcome that arrives at
      ;; settlement.
      ((and (not (job-terminal-status-p (tracked-job-status job)))
            (null (tracked-job-read-output job)))
       "")
      (t
       (let ((text (if (tracked-job-read-output job)
                       (funcall (tracked-job-read-output job))
                       (or (tracked-job-output job) ""))))
         (setf (tracked-job-pending-output job) text)
         text)))))

(defmethod job-registry-claim-peeked-output ((registry local-job-registry)
                                            id &optional caller)
  "Take ID's peeked output, so no reader reports it a second time.

Answers the claimed text.  A job nobody peeked answers the empty string: a claim is
a delivery decision, never a read."
  (let* ((job (%expect registry id))
         (peeked (tracked-job-pending-output job)))
    (%assert-access job caller)
    (if (eq peeked +no-peeked-output+)
        ""
        (progn
          (setf (tracked-job-pending-output job) +no-peeked-output+)
          peeked))))

(defmethod job-registry-read ((registry local-job-registry) id &optional caller)
  "Read ID's next stream delta, or its idempotent final output after settlement."
  (let ((job (%expect registry id)))
    (%assert-access job caller)
    (let ((peeked (tracked-job-pending-output job))
          (text nil))
      (if (not (eq peeked +no-peeked-output+))
          ;; A notice already drained this delta; the reader claims it rather than
          ;; asking the producer for a second, emptier one.
          (setf text peeked
                (tracked-job-pending-output job) +no-peeked-output+)
          (setf text (if (tracked-job-read-output job)
                         (funcall (tracked-job-read-output job))
                         (if (job-terminal-status-p (tracked-job-status job))
                             (or (tracked-job-output job) "")
                             ""))))
      (when (job-terminal-status-p (tracked-job-status job))
        (setf (tracked-job-reported job) t))
      (list :text text :snapshot (%snapshot job)))))

(defmethod job-registry-kill ((registry local-job-registry)
                              id &optional caller reason)
  "Request cancellation, then mark ID stopping and reported."
  (let ((job (%expect registry id)))
    (%assert-access job caller)
    (if (job-terminal-status-p (tracked-job-status job))
        (progn (setf (tracked-job-reported job) t) :already-finished)
        (progn
          ;; Cancel first so a throw leaves both lifecycle and notice state unchanged.
          (funcall (tracked-job-cancel job) reason)
          (setf (tracked-job-status job) :stopping
                (tracked-job-reported job) t)
          (%notify-changed registry (tracked-job-owner job))
          :requested))))

;;; ---------------------------------------------------------------------------
;;; wait
;;; ---------------------------------------------------------------------------

(defmethod job-registry-wait ((registry local-job-registry)
                              id timeout-ms &optional caller signal)
  "Wait for settlement or TIMEOUT-MS without cancelling the job.

Caller abort cancels only this wait.  Settlement releases every waiter before it
announces completion, so a wait owed its terminal snapshot still receives it."
  (let ((job (%expect registry id)))
    (%assert-access job caller)
    (unless (and (realp timeout-ms)
                 (if (floatp timeout-ms)
                     (and (not (sb-ext:float-nan-p timeout-ms))
                          (not (sb-ext:float-infinity-p timeout-ms))
                          (plusp timeout-ms))
                     (plusp timeout-ms)))
      (error 'invalid-wait-timeout-error :value timeout-ms))
    (unless (job-terminal-status-p (tracked-job-status job))
      (when (and signal (abort-signal-aborted-p signal))
        (error 'wait-aborted-error))
      ;; Abort removes the waiter synchronously so same-tick settlement cannot
      ;; suppress a notice for a wait that will reject.
      (incf (tracked-job-waiters job))
      (let ((counted t)
            (release (make-job-completion))
            (deadline (make-deadline signal (/ timeout-ms 1000) +task-wait-timeout+))
            (resolver nil))
        (labels ((uncount ()
                   (when counted
                     (setf counted nil)
                     (decf (tracked-job-waiters job)))))
          ;; The scoped deadline distinguishes a successful wait timeout from
          ;; caller cancellation, and clears its timer on every exit.
          (unwind-protect
               (progn
                 (setf resolver
                       (lambda ()
                         (setf (tracked-job-wait-resolvers job)
                               (remove resolver (tracked-job-wait-resolvers job) :test #'eq))
                         (job-completion-settle release :settled)))
                 (setf (tracked-job-wait-resolvers job)
                       (append (tracked-job-wait-resolvers job) (list resolver)))
                 (let* ((fused (deadline-signal deadline))
                        (unlisten
                          (abort-signal-listen
                           fused
                           (lambda (reason)
                             (declare (ignore reason))
                             (setf (tracked-job-wait-resolvers job)
                                   (remove resolver (tracked-job-wait-resolvers job) :test #'eq))
                             (if (timeout-of fused +task-wait-timeout+)
                                 (job-completion-settle release :timeout)
                                 (progn (uncount)
                                        (job-completion-settle release :aborted)))))))
                   (unwind-protect
                        (let ((settlement (job-completion-await release)))
                          (when (eq settlement :aborted)
                            (error 'wait-aborted-error)))
                     (funcall unlisten))))
            (uncount)
            (deadline-dispose deadline)))))
    (when (job-terminal-status-p (tracked-job-status job))
      (setf (tracked-job-reported job) t))
    (%snapshot job)))

;;; ---------------------------------------------------------------------------
;;; Registration entries
;;; ---------------------------------------------------------------------------

(defmethod job-registry-on-job-done ((registry local-job-registry) ctx listener)
  "Register LISTENER through CTX, answering the exact disposer."
  (scoped-layers-effect (%layers registry) ctx
                        (lambda (layer)
                          (anonymous-entries-append (job-layer-listeners layer)
                                                    listener))
                        :label "jobs.onJobDone()"))

(defmethod job-registry-on-jobs-changed ((registry local-job-registry) ctx listener)
  "Register the visible-set observer LISTENER through CTX."
  (scoped-layers-effect (%layers registry) ctx
                        (lambda (layer)
                          (anonymous-entries-append (job-layer-changed layer)
                                                    listener))
                        :label "jobs.onJobsChanged()"))

(defmethod job-registry-attach-controller ((registry local-job-registry) ctx name)
  "Attach one controller through CTX; one token per call keeps duplicate labels
independently disposable."
  (let ((token (gensym (string name))))
    (scoped-layers-effect (%layers registry) ctx
                          (lambda (layer)
                            (anonymous-entries-append (job-layer-controllers layer)
                                                      token))
                          :label "jobs.attachController()")))
