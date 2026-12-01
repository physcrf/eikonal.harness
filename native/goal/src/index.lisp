;;;; index.lisp --- the goal projection and the goal service
;;;;
;;;; Port of `goal/goal/src/index.ts' (with the pure declarations of `types.ts'
;;;; and `domain.ts' folded in).  A goal is a same-session objective whose whole
;;;; lifecycle is written to the owning session log as `goal/change' events, so
;;;; resume and fork restore it.  Reads and mutations are compare-and-set on an
;;;; exact revision, and automatic continuation is process-local activation, never
;;;; durable.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Durable spellings are keywords, and an absent member is NIL
;;;;     `goal/change', the six operations, and the four phases are keywords
;;;;     here, as everywhere in this port.  A member upstream omits reads NIL,
;;;;     which is also what JSON false reads; no member whose text reaches a
;;;;     caller is meaningfully false, so nothing is lost.
;;;;   `edit' decides presence by value, not by key
;;;;     `request.objective === undefined' becomes `(NULL (GETF REQUEST
;;;;     :OBJECTIVE))', so a member present-but-NULL counts as omitted.  The two
;;;;     are the same value here, and upstream's `{objective: undefined}' is the
;;;;     shape a caller means by it.
;;;;   The projection schema is not a strict object
;;;;     `zod.object(...).strict()' has no counterpart: SCHEMA-OBJECT keeps an
;;;;     undeclared key rather than refusing it.  The fold never produces one, so
;;;;     the only observable case is a hand-built state, which this port accepts.
;;;;     The cross-field rules zod states through `.superRefine' are a
;;;;     SCHEMA-TRANSFORM callback, which is the same stage.
;;;;   The positive and integer constraints are SCHEMA-MIN/SCHEMA-STEP
;;;;     `zod.number().int().positive()' is SCHEMA-STEP 1 with SCHEMA-MIN 1 and
;;;;     `.nonnegative()' is SCHEMA-NATURAL; the wording differs, the accepted
;;;;     set does not.
;;;;   A `user/message' without a source is not an error
;;;;     Upstream reads `event.data.source.kind' and would throw on a message
;;;;     that carries no source.  GETF answers NIL for a missing nested key, so
;;;;     such an event is merely not a goal message.
;;;;   The config schema declares the bound but ACTIVATE enforces it
;;;;     `static Config' is `z.number().default(256)' with no lower bound, so a
;;;;     negative cap survives validation and is refused by RESOLVE-MAX-GOAL-
;;;;     ROUNDS with GOAL_INVALID_MAX_ROUNDS.  Declaring the bound in the schema
;;;;     instead would refuse it with a Cordis VALIDATION-ERROR and lose the code.
;;;;   No typert boundary
;;;;     `@Remote' decorators and `TypertRemoteService' exist to move a Goal over
;;;;     the wire.  `dsh-typert-protocol' is recorded as not ported, so the
;;;;     members are generic functions and REMOTE-EXPORT-CREATE stays as the one
;;;;     wired-shaped call.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' becomes GOAL-SERVICE, a plain DEFINE-SERVICE class
;;;;     that does NOT inherit `cordis:service': the adapter provides the instance
;;;;     under the consumer-visible key, and a framework service would be
;;;;     activated a second time by that provide.  The agent registry, the
;;;;     projection registry, the registration context, the listener capability,
;;;;     and the emitter capability are constructor arguments; ACTIVATE keeps every
;;;;     disposer and DEACTIVATE runs them in reverse.  The legacy protocol is
;;;;     bridged both ways at the end of this file, so a native consumer sees the
;;;;     legacy service the tree still mounts and a legacy caller sees a native
;;;;     one.

(in-package #:eikonal.harness.native.goal)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +GOAL-SERVICE-NAME+ and +DEFAULT-MAX-GOAL-ROUNDS+ are imported from the legacy
;;; package and re-exported: the row's `:provide' alist maps this service onto the
;;; consumer-visible key, and the source suite and legacy service also name the
;;; default cap, so both spellings must answer one symbol and one number.

(defparameter +goal-config-schema+
  (schemastery:schema-object
   (list :default-max-goal-rounds
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-max-goal-rounds+)))
  "The deployment configuration a goal service accepts.

The one field is the round cap a create request that omits its own gets.  The
schema states the shape only: an out-of-range cap has to reach
RESOLVE-MAX-GOAL-ROUNDS, which refuses it with GOAL_INVALID_MAX_ROUNDS rather than
a schema failure a caller cannot route on.")

;;; ---------------------------------------------------------------------------
;;; The projection
;;; ---------------------------------------------------------------------------

(defun %positive-integer-schema ()
  "A schema accepting integers of one or more."
  (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1))

(defparameter +goal-projection-schema+
  (schemastery:schema-union
   (list (schemastery:schema-object
          (list :goal (schemastery:schema-object
                       (list :id (schemastery:schema-min
                                  (schemastery:schema-string) 1)
                             :revision (%positive-integer-schema)
                             :objective (schemastery:schema-min
                                         (schemastery:schema-string) 1)
                             :phase (schemastery:schema-union
                                     (list (schemastery:schema-const :active)
                                           (schemastery:schema-const :paused)
                                           (schemastery:schema-const :blocked)
                                           (schemastery:schema-const :complete)))
                             :blocked-reason (schemastery:schema-object
                                              (list :code (schemastery:schema-string)
                                                    :message (schemastery:schema-string)))
                             :max-goal-rounds (%positive-integer-schema)))
                :rounds-started (schemastery:schema-natural)
                :created-at (schemastery:schema-number)
                :updated-at (schemastery:schema-number)))
         (schemastery:schema-const 'null)))
  "The wire payload schema of the `goal' projection: the current goal or `NULL'.

`BLOCKED-REASON' is declared but not required, which is what makes an omitted
member survive SCHEMA-OBJECT's drop rule; upstream marks it `.optional' for the
same effect.")

(defun %validate-goal-projection-state (state)
  "Check STATE's cross-field rules and answer it.

The rules zod states through `.superRefine': a current goal's id is retained among
the seen ids, its update cannot precede its creation, and its admitted rounds
cannot exceed its configured cap.  The uniqueness of the seen ids is the `.refine'
on the array and is checked whatever the current goal is."
  (let ((seen (getf state :seen-goal-ids)))
    (unless (= (length seen) (length (remove-duplicates seen :test #'equal)))
      (error 'schemastery:validation-error :message "seen goal ids must be unique"))
    (let ((current (getf state :current)))
      ;; NIL is the empty-object default an omitted member falls back to, and
      ;; `NULL' is the stated absence; both mean there is no current goal.
      (unless (or (null current) (json-null-p current))
        (let* ((goal (getf current :goal))
               (created-at (getf current :created-at))
               (updated-at (getf current :updated-at)))
          (unless (find (getf goal :id) seen :test #'equal)
            (error 'schemastery:validation-error
                   :message "current goal id must be retained among seen goal ids"))
          (when (< updated-at created-at)
            (error 'schemastery:validation-error
                   :message "current goal update cannot precede its creation"))
          (when (> (getf current :rounds-started) (getf goal :max-goal-rounds))
            (error 'schemastery:validation-error
                   :message "current goal rounds cannot exceed its configured limit")))))
    state))

(defparameter +goal-projection-state-schema+
  (schemastery:schema-transform
   (schemastery:schema-object
    (list :current +goal-projection-schema+
          :seen-goal-ids (schemastery:schema-array
                          (schemastery:schema-min (schemastery:schema-string) 1))
          :failure (schemastery:schema-union
                    (list (schemastery:schema-min (schemastery:schema-string) 1)
                          (schemastery:schema-const 'null)))))
   #'%validate-goal-projection-state
   t)
  "The strict checkpoint state: the current goal, the ids already created, and the
first replay failure.

The transform's callback runs the cross-field rules after the shape has resolved
and answers the state unchanged, which is upstream's schema plus `.superRefine'.")

(defun %goal-fold-state (state)
  "Build a mutable fold accumulator from one projection STATE."
  (let ((current (getf state :current))
        (consp-current (consp (getf state :current))))
    (%make-goal-fold-state
     :goal (when consp-current (getf current :goal))
     :rounds-started (if consp-current (getf current :rounds-started) 0)
     :created-at (and consp-current (getf current :created-at))
     :updated-at (and consp-current (getf current :updated-at))
     :last-ref nil
     :seen-goal-ids (coerce (getf state :seen-goal-ids) 'list))))

(defun %goal-projection-state (fold)
  "Convert a fold accumulator back into a checkpoint-safe projection."
  (let ((goal (goal-fold-state-goal fold)))
    (list :current
          (if (null goal)
              'null
              (let ((created-at (goal-fold-state-created-at fold))
                    (updated-at (goal-fold-state-updated-at fold)))
                (when (or (null created-at) (null updated-at))
                  (error 'goal-fold-error
                         :message "current goal fold lacks timestamps"))
                (list :goal (copy-list goal)
                      :rounds-started (goal-fold-state-rounds-started fold)
                      :created-at created-at
                      :updated-at updated-at)))
          :seen-goal-ids (coerce (goal-fold-state-seen-goal-ids fold) 'vector)
          :failure 'null)))

(defun %condition-text (condition)
  "CONDITION as the text a replay failure records.

Upstream reads `.message' off an Error and stringifies anything else; a fold
refusal carries its sentence in its own slot, and anything else is printed."
  (if (typep condition 'goal-fold-error)
      (goal-fold-error-message condition)
      (princ-to-string condition)))

(defun apply-goal-projection (state event)
  "Fold one committed session EVENT into the durable goal projection.

An event this unit does not own answers STATE itself, which is what produces no
downstream work.  The first invalid owned event is retained in `:FAILURE'; host
access refuses that state, while the client view stays at the last valid goal."
  (unless (json-null-p (getf state :failure))
    (return-from apply-goal-projection state))
  (let ((type (event-type event)))
    (unless (or (eq type :goal/change)
                (and (eq type :user/message)
                     (eq (message-source-kind (message-source (event-data event)))
                         :goal)))
      (return-from apply-goal-projection state)))
  (let ((folded (%goal-fold-state state)))
    (handler-case
        (progn (apply-goal-event folded event)
               (%goal-projection-state folded))
      (error (condition)
        (list :current (getf state :current)
              :seen-goal-ids (getf state :seen-goal-ids)
              :failure (format nil "goal replay failed at session event ~a: ~a"
                               (event-seq event) (%condition-text condition)))))))

(defparameter +goal-projection-definition+
  (make-projection-definition
   :key +goal-projection-key+
   :state-schema +goal-projection-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :current 'null :seen-goal-ids #() :failure 'null))
   :apply #'apply-goal-projection
   :wire-view-schema +goal-projection-schema+
   :wire-view (lambda (state) (getf state :current))
   :state-version 6)
  "Projection of the durable current goal and its admitted rounds.

The state version is 6, as upstream's is: it is the persisted-cache invalidation
version, so a row written by an older fold is discarded rather than
forward-applied into garbage.

The wire view is the state's `:CURRENT' entry unsplit, so `NULL' reaches a client
as JSON null rather than being folded into NIL.")

;;; ---------------------------------------------------------------------------
;;; The deployment defaults
;;; ---------------------------------------------------------------------------

(defun resolve-max-goal-rounds (value)
  "VALUE as a positive safe integer, or refuse it with GOAL_INVALID_MAX_ROUNDS."
  (unless (and (%safe-integer-p value) (>= value 1))
    (error 'goal-invalid-max-rounds-error
           :message "maxGoalRounds must be a positive safe integer"))
  value)

(defun resolve-config (config)
  "Validate a deployment configuration and materialize its default.

Missing, NIL, and explicit values are all accepted; only a value that is not a
positive safe integer is refused.  Answers a detached plist holding the one
resolved field."
  (let* ((entries (if (listp config) config '()))
         (value (getf entries :default-max-goal-rounds)))
    (list :default-max-goal-rounds
          (resolve-max-goal-rounds (if (null value) +default-max-goal-rounds+ value)))))

(defun %resolve-objective (value)
  "VALUE trimmed, or refuse it with GOAL_INVALID_OBJECTIVE."
  (unless (and (stringp value) (plusp (length (%trim value))))
    (error 'goal-invalid-objective-error
           :message "goal objective must be a non-empty string"))
  (%trim value))

(defun %resolve-create-goal (request default-max-goal-rounds)
  "Materialize the deployment default and validate one create REQUEST."
  (let ((cap (getf request :max-goal-rounds)))
    (list :objective (%resolve-objective (getf request :objective))
          :max-goal-rounds (resolve-max-goal-rounds
                            (if (null cap) default-max-goal-rounds cap)))))

(defun %resolve-block-reason (reason)
  "Validate and detach one policy-owned blocker explanation."
  (let* ((record (and (consp reason) reason))
         (code (getf record :code))
         (message (getf record :message)))
    (unless (and (stringp code)
                 (cl-ppcre:scan +lower-kebab-scanner+ code)
                 (stringp message)
                 (plusp (length (%trim message))))
      (error 'goal-invalid-block-reason-error
             :message "goal block reason requires a lower-kebab-case code and a non-empty message"))
    (list :code code :message (%trim message))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service goal-service
    (:documentation
     "The goal service, registered as the `goals' service.

Owns the durable goal projection and the process-local activation of the current
goal.  AGENTS is the agent registry the live-instance check reads, PROJECTIONS the
projection registry the durable state lives in, and CONTEXT the registration
context that owns the projection handle and routes the scoped `goal/changed'
notification.  ON is the host listener capability the two lifecycle listeners are
installed through and EMIT the host emitter capability `goal/activation-changed'
is announced with; CONFIGURATION is the row's own config, so the deployment
default travels as data.

Activation is process-local and never persisted.  A create or resume arms it, and
every other mutation disarms it; an `agent/created' edge disarms it too, so a
resumed session does not continue a goal nobody re-armed.  ACTIVATE keeps every
disposer and DEACTIVATE runs them in reverse, so unloading the providing fiber
withdraws the `agent/created' listener, the projection unit, and the
`session/event' listener together.")
  ((context :initarg :context :reader goal-service-context)
   (agents :initarg :agents :reader goal-service-agents)
   (projections :initarg :projections :reader goal-service-projections)
   (on :initarg :on :reader goal-service-on)
   (emit :initarg :emit :reader goal-service-emit)
   (configuration :initarg :configuration :initform nil
                  :reader goal-service-configuration)
   (resolved :initform nil :accessor goal-service-resolved)
   (runtime-states :initform nil :accessor goal-service-runtime-states)
   ;; 0.2.1-rc.3: the registration's retained reader.
   (projection-handle :initform nil :accessor goal-service-projection-handle)
   (disposers :initform '() :accessor goal-service-disposers)))

(defun %service-requirement (service)
  "Refuse a construction that omits one of the service's mandatory dependencies."
  (dolist (entry (list (cons :agents (goal-service-agents service))
                       (cons :projections (goal-service-projections service))
                       (cons :context (goal-service-context service))
                       (cons :on (goal-service-on service))
                       (cons :emit (goal-service-emit service))))
    (unless (cdr entry)
      (error "goal service requires ~a as a constructor argument" (car entry))))
  service)

(defmethod activate ((service goal-service))
  "Resolve the deployment default, then install the three registrations.

The configuration is resolved before any registration, so a refused cap leaves
the projection registry and every listener untouched.  Every disposer is kept the
moment it lands and DEACTIVATE reverses them, which is what withdraws the
`session/event' listener first, then the projection unit, then the
`agent/created' listener."
  (let ((disposers '()))
    (labels ((keep (dispose)
               (setf disposers (append disposers (list dispose))
                     (goal-service-disposers service) disposers)))
      (%service-requirement service)
      (setf (goal-service-disposers service) '()
            (goal-service-resolved service)
            (resolve-config (goal-service-configuration service))
            (goal-service-runtime-states service)
            (make-hash-table :test #'eq :weakness :key)
            (goal-service-projection-handle service) nil)
      (handler-case
          (progn
            ;; A session-start edge never continues a goal on its own authority;
            ;; the lifecycle owner re-arms it with RESUME after the driver is
            ;; loaded.
            (keep (funcall (goal-service-on service)
                           'agent/created
                           (lambda (payload)
                             (%set-activation service
                                              (agent-session (getf payload :agent))
                                              :disarmed))))
            (let ((handle
                    (session-projection-registry-register
                     (goal-service-projections service)
                     (goal-service-context service)
                     +goal-projection-definition+)))
              (setf (goal-service-projection-handle service) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            ;; The append that commits a mutation resolves the activation this
            ;; listener records, so an append that lands disarms or arms the
            ;; session atomically.
            (keep (funcall (goal-service-on service)
                           'session/event
                           (lambda (session event)
                             (when (eq (event-type event) :goal/change)
                               (let* ((runtime (%runtime-state service session))
                                      (pending (getf runtime :pending))
                                      (activation (if (and pending
                                                           (eql (getf pending :offset)
                                                                (event-seq event)))
                                                      (getf pending :activation)
                                                      :disarmed)))
                                 (%set-activation service session activation))))))
            service)
        (error (condition)
          (deactivate service)
          (error condition))))))

(defmethod deactivate ((service goal-service))
  "Withdraw the listeners, release the projection unit, and clear the activation.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released handle is already disposed.  The
runtime activation table is process-local, so it is dropped with the service."
  (dolist (dispose (reverse (goal-service-disposers service)))
    (funcall dispose))
  (setf (goal-service-disposers service) '()
        (goal-service-projection-handle service) nil
        (goal-service-runtime-states service) nil
        (goal-service-resolved service) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Reading the durable state
;;; ---------------------------------------------------------------------------

(defun %state (service session)
  "SESSION's current durable goal projection, or `NULL' when there is none.

Refuses a retained replay failure and a missing registration, the two shapes a
caller cannot tell apart from a valid empty state.  The projection registry is the
constructor argument, so this reads no service out of the surrounding context."
  (let ((registry (goal-service-projections service)))
    (multiple-value-bind (state present)
        (session-projection-registry-state-of registry session +goal-projection-key+)
      (unless present
        (error 'goal-projection-missing-error))
      (let ((failure (getf state :failure)))
        (unless (json-null-p failure)
          (error 'goal-replay-failure-error :message failure)))
      (getf state :current))))

(defun %runtime-state (service session)
  "SESSION's process-local activation record, created disarmed on first touch."
  (or (gethash session (goal-service-runtime-states service))
      (setf (gethash session (goal-service-runtime-states service))
            (list :activation :disarmed :pending nil))))

(defun %view (service state runtime)
  "Build one detached live view of STATE, or NIL when no goal is current."
  (declare (ignore service))
  (when (consp state)
    (append (copy-list (getf state :goal))
            (list :rounds-started (getf state :rounds-started)
                  :created-at (getf state :created-at)
                  :updated-at (getf state :updated-at)
                  :activation (getf runtime :activation)))))

(defun %assert-live (service agent)
  "Require AGENT to be the exact instance the registry holds under its id.

A fresh agent with a matching id is not the live one: the session it carries is a
different object, so its goal would be a different log.  The registry is the
constructor argument, so this reads no service out of the surrounding context."
  (let ((registry (goal-service-agents service)))
    (unless (eq (agent-registry-get registry (agent-id agent)) agent)
      (error 'goal-agent-not-live-error
             :message (format nil "agent ~s is not live in this registry"
                              (agent-id agent))))))

(defun %set-activation (service session activation)
  "Record SESSION's process-local ACTIVATION and announce a real change.

The announcement is emitted only when the value moves and only while the
projection holds a valid state, which is what keeps a failure channel from
publishing a goal it cannot trust.  EMIT is the host emitter capability, so the
service names no Cordis context for this event."
  (let ((runtime (%runtime-state service session)))
    (when (eq (getf runtime :activation) activation)
      (return-from %set-activation nil))
    (setf (getf runtime :activation) activation)
    (let ((state
            (projection-handle-state-of
             (goal-service-projection-handle service) session)))
      (progn
        (unless (json-null-p (getf state :failure))
          (return-from %set-activation nil))
        (let ((goal (%view service (getf state :current) runtime)))
          (funcall (goal-service-emit service)
                   'goal/activation-changed
                   (list* :session-id (session-id session)
                          (when goal
                            (list :goal (list :id (getf goal :id)
                                              :revision (getf goal :revision)
                                              :activation (getf goal :activation))))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Compare-and-set mutation plumbing
;;; ---------------------------------------------------------------------------

(defun %prepare-mutation (service agent)
  "Resolve the durable and process-local state one mutation reads.

Answers two values: the current projection or `NULL', and the runtime record."
  (%assert-live service agent)
  (let ((session (agent-session agent)))
    (values (%state service session) (%runtime-state service session))))

(defun %expect-current (service state ref)
  "Require REF to name STATE's current revision, and answer that projection."
  (declare (ignore service))
  (when (null (consp state))
    (error 'goal-not-found-error :message "no current goal"))
  (let ((current (getf state :goal)))
    (unless (and (equal (getf ref :id) (getf current :id))
                 (eql (getf ref :revision) (getf current :revision)))
      (error 'goal-stale-revision-error
             :message (format nil "stale goal ref ~s revision ~a; current is ~s revision ~a"
                              (getf ref :id) (getf ref :revision)
                              (getf current :id) (getf current :revision))))
    state))

(defun %with-phase (current phase &optional blocked-reason blocked-reason-p)
  "CURRENT as its next revision carrying PHASE.

A blocker explanation rides only when BLOCKED-REASON-P is set, so every
transition but BLOCK drops the reason the previous phase may have carried."
  (append (list :id (getf current :id)
                :revision (1+ (getf current :revision))
                :objective (getf current :objective)
                :phase phase
                :max-goal-rounds (getf current :max-goal-rounds))
          (when blocked-reason-p (list :blocked-reason blocked-reason))))

(defun %transition-error (current operation allowed)
  "Signal the stable refusal for an illegal lifecycle transition."
  (error 'goal-invalid-transition-error
         :message (format nil "cannot ~a goal ~s from phase ~a; expected ~{~a~^ or ~}"
                          (%name-text operation) (getf current :id)
                          (%name-text (getf current :phase))
                          (mapcar #'%name-text allowed))))

(defun %next-mutation-time (state)
  "STATE's next timestamp, clamped against backward wall-clock movement."
  (max (cosmokit:now-milliseconds) (getf state :updated-at)))

(defun %commit-current (service agent state runtime operation goal activation)
  "Commit one mutation that retains the current counters and creation time."
  (%commit-snapshot service agent runtime operation goal
                    (getf state :rounds-started) (getf state :created-at)
                    (%next-mutation-time state) activation))

(defun %commit-snapshot (service agent runtime operation goal rounds-started
                         created-at updated-at activation)
  "Build, commit, and answer one full-snapshot mutation."
  (let ((change (list :kind :goal/change
                      :version +goal-change-version+
                      :operation operation
                      :goal goal
                      :rounds-started rounds-started
                      :created-at created-at
                      :updated-at updated-at)))
    (%commit service agent runtime change activation)
    (append (copy-list goal)
            (list :rounds-started rounds-started
                  :created-at created-at
                  :updated-at updated-at
                  :activation (getf runtime :activation)))))

(defun %commit (service agent runtime change activation)
  "Commit CHANGE to the goal log and notify the live event stream.

The activation the append decides is parked on RUNTIME before the append and
resolved by the `session/event' listener while the append is in flight, so the
durable change and the process-local edge cannot diverge.  The parked record is
cleared in an UNWIND-PROTECT, because a refused append must not leave a pending
activation for a later, unrelated event to consume."
  (let* ((session (agent-session agent))
         (context (goal-service-context service))
         (ref (goal-change-ref change))
         (offset (session-next-seq session)))
    (setf (getf runtime :pending) (list :offset offset :activation activation))
    (unwind-protect
         (let ((event (session-append session :goal/change change)))
           (when (eql offset (event-seq event))
             (setf (getf runtime :activation) activation)))
      (setf (getf runtime :pending) nil))
    (let* ((goal (%view service (%state service session) runtime))
           (notification (list* :operation (getf change :operation)
                                :ref (copy-list ref)
                                (when goal (list :goal goal)))))
      ;; The scoped dispatcher rides the registration context: it injects the
      ;; agent into the payload and contains a throwing listener, which a plain
      ;; context emit would not.
      (agent-dispatch-emit (agent-events context agent) 'goal/changed
                           (list :change notification)))))

;;; ---------------------------------------------------------------------------
;;; The lifecycle
;;; ---------------------------------------------------------------------------

(defgeneric goal-service-get (service agent)
  (:documentation
   "Read AGENT's current goal, or NIL when none is current."))

(defmethod goal-service-get ((service goal-service) agent)
  (%assert-live service agent)
  (let ((session (agent-session agent)))
    (%view service (%state service session) (%runtime-state service session))))

(defgeneric goal-service-disarm (service agent)
  (:documentation
   "Remove process-local continuation authority without writing a revision.

A lifecycle owner calls this before unloading a driver; a later human-authorized
resume records the new activation edge."))

(defmethod goal-service-disarm ((service goal-service) agent)
  (%assert-live service agent)
  (let ((session (agent-session agent)))
    (%set-activation service session :disarmed)
    (%view service (%state service session) (%runtime-state service session))))

(defgeneric goal-service-create (service agent request)
  (:documentation
   "Create and arm a goal for AGENT.

A completed goal may be replaced; every other current phase must be cleared or
resumed instead."))

(defmethod goal-service-create ((service goal-service) agent request)
  (let* ((spec (%resolve-create-goal
                request
                (getf (goal-service-resolved service) :default-max-goal-rounds)))
         (current nil))
    (multiple-value-bind (state runtime) (%prepare-mutation service agent)
      (setf current (and (consp state) (getf state :goal)))
      (when (and current (not (eq (getf current :phase) :complete)))
        (error 'goal-already-exists-error
               :message (format nil "goal ~s already exists with phase ~a"
                                (getf current :id) (%name-text (getf current :phase)))))
      (let ((now (cosmokit:now-milliseconds)))
        (%commit-snapshot service agent runtime :create
                          (list :id (format nil "goal-~a" (random-uuid))
                                :revision 1
                                :objective (getf spec :objective)
                                :phase :active
                                :max-goal-rounds (getf spec :max-goal-rounds))
                          0 now now :armed)))))

(defgeneric goal-service-edit (service agent ref request)
  (:documentation
   "Edit the objective and/or the round cap without changing the phase."))

(defmethod goal-service-edit ((service goal-service) agent ref request)
  (multiple-value-bind (state runtime) (%prepare-mutation service agent)
    (let* ((current-state (%expect-current service state ref))
           (current (getf current-state :goal))
           (objective (getf request :objective))
           (cap (getf request :max-goal-rounds)))
      (when (and (null objective) (null cap))
        (error 'goal-invalid-edit-error
               :message "goal edit requires objective and/or maxGoalRounds"))
      (let ((goal (copy-list current)))
        (setf (getf goal :revision) (1+ (getf current :revision)))
        (when objective
          (setf (getf goal :objective) (%resolve-objective objective)))
        (when cap
          (setf (getf goal :max-goal-rounds) (resolve-max-goal-rounds cap)))
        (%commit-current service agent current-state runtime :edit goal
                         (getf runtime :activation))))))

(defun %transition (service agent ref operation allowed phase activation)
  "Shared validated phase transition."
  (multiple-value-bind (state runtime) (%prepare-mutation service agent)
    (let* ((current-state (%expect-current service state ref))
           (current (getf current-state :goal)))
      (unless (member (getf current :phase) allowed)
        (%transition-error current operation allowed))
      (%commit-current service agent current-state runtime operation
                       (%with-phase current phase) activation))))

(defgeneric goal-service-pause (service agent ref)
  (:documentation
   "Pause an active goal and disarm automatic continuation."))

(defmethod goal-service-pause ((service goal-service) agent ref)
  (%transition service agent ref :pause '(:active) :paused :disarmed))

(defgeneric goal-service-resume (service agent ref)
  (:documentation
   "Resume and arm a stopped goal, or rearm an active one after a session start,
while its round budget still has capacity."))

(defmethod goal-service-resume ((service goal-service) agent ref)
  (multiple-value-bind (state runtime) (%prepare-mutation service agent)
    (let* ((current-state (%expect-current service state ref))
           (current (getf current-state :goal))
           (resumable '(:active :paused :blocked)))
      (unless (member (getf current :phase) resumable)
        (%transition-error current :resume resumable))
      (when (and (eq (getf current :phase) :active)
                 (eq (getf runtime :activation) :armed))
        (error 'goal-invalid-transition-error
               :message (format nil "goal ~s is already active and armed"
                                (getf current :id))))
      (when (>= (getf current-state :rounds-started) (getf current :max-goal-rounds))
        (error 'goal-invalid-transition-error
               :message (format nil "goal ~s exhausted ~a goal rounds; increase maxGoalRounds before resuming"
                                (getf current :id) (getf current :max-goal-rounds))))
      (%commit-current service agent current-state runtime :resume
                       (%with-phase current :active) :armed))))

(defgeneric goal-service-complete (service agent ref)
  (:documentation
   "Mark a current non-complete goal complete and disarm it."))

(defmethod goal-service-complete ((service goal-service) agent ref)
  (%transition service agent ref :complete '(:active :paused :blocked) :complete :disarmed))

(defgeneric goal-service-block (service agent ref reason)
  (:documentation
   "Mark an active goal blocked and disarm it, recording the reason durably."))

(defmethod goal-service-block ((service goal-service) agent ref reason)
  (multiple-value-bind (state runtime) (%prepare-mutation service agent)
    (let* ((current-state (%expect-current service state ref))
           (current (getf current-state :goal)))
      (unless (eq (getf current :phase) :active)
        (%transition-error current :block '(:active)))
      (%commit-current service agent current-state runtime :block
                       (%with-phase current :blocked (%resolve-block-reason reason) t)
                       :disarmed))))

(defgeneric goal-service-clear (service agent ref)
  (:documentation
   "Clear the current goal, retaining a durable tombstone and the history.

Answers the tombstone ref, whose revision is one past the cleared snapshot."))

(defmethod goal-service-clear ((service goal-service) agent ref)
  (multiple-value-bind (state runtime) (%prepare-mutation service agent)
    (let* ((current-state (%expect-current service state ref))
           (current (getf current-state :goal))
           (tombstone (list :id (getf current :id)
                            :revision (1+ (getf current :revision)))))
      (%commit service agent runtime
               (list :kind :goal/change
                     :version +goal-change-version+
                     :operation :clear
                     :cleared tombstone
                     :cleared-at (%next-mutation-time current-state))
               :disarmed)
      (copy-list tombstone))))

(defgeneric goal-service-remote-export-create (service agent request)
  (:documentation
   "Create one goal through the wired-shaped call and answer its identity."))

(defmethod goal-service-remote-export-create ((service goal-service) agent request)
  (let ((view (goal-service-create service agent request)))
    (list :ref (list :id (getf view :id) :revision (getf view :revision)))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; Two directions, because the tree row is not swapped yet.
;;;
;;; Native consumer, legacy provider
;;;   The standard driver still mounts the legacy GOAL-SERVICE plugin, and the
;;;   hosted rules of the native consumers resolve that instance through
;;;   +GOAL-SERVICE-NAME+.  Every native generic above therefore dispatches the
;;;   legacy class onto the legacy function of the same role, so the object the
;;;   tree provides answers a native consumer unchanged.
;;;
;;; Legacy consumer, native provider
;;;   The legacy protocol is a set of plain functions over three slot accessors
;;;   and CORDIS:SERVICE-CTX.  Specializing those accessors on this class makes
;;;   every legacy operation work on the object the adapter provides under
;;;   +GOAL-SERVICE-NAME+, so a consumer that has not switched its imports keeps
;;;   working while the row is swapped.
;;;
;;; The bridge goes away with the legacy package.

(defmethod goal-service-get
    ((service eikonal.harness.goal.goal:goal-service) agent)
  (eikonal.harness.goal.goal:goal-service-get service agent))

(defmethod goal-service-disarm
    ((service eikonal.harness.goal.goal:goal-service) agent)
  (eikonal.harness.goal.goal:goal-service-disarm service agent))

(defmethod goal-service-create
    ((service eikonal.harness.goal.goal:goal-service) agent request)
  (eikonal.harness.goal.goal:goal-service-create service agent request))

(defmethod goal-service-edit
    ((service eikonal.harness.goal.goal:goal-service) agent ref request)
  (eikonal.harness.goal.goal:goal-service-edit service agent ref request))

(defmethod goal-service-pause
    ((service eikonal.harness.goal.goal:goal-service) agent ref)
  (eikonal.harness.goal.goal:goal-service-pause service agent ref))

(defmethod goal-service-resume
    ((service eikonal.harness.goal.goal:goal-service) agent ref)
  (eikonal.harness.goal.goal:goal-service-resume service agent ref))

(defmethod goal-service-complete
    ((service eikonal.harness.goal.goal:goal-service) agent ref)
  (eikonal.harness.goal.goal:goal-service-complete service agent ref))

(defmethod goal-service-block
    ((service eikonal.harness.goal.goal:goal-service) agent ref reason)
  (eikonal.harness.goal.goal:goal-service-block service agent ref reason))

(defmethod goal-service-clear
    ((service eikonal.harness.goal.goal:goal-service) agent ref)
  (eikonal.harness.goal.goal:goal-service-clear service agent ref))

(defmethod goal-service-remote-export-create
    ((service eikonal.harness.goal.goal:goal-service) agent request)
  (eikonal.harness.goal.goal:goal-service-remote-export-create
   service agent request))

;;; The legacy protocol reads these three slot accessors and the registration
;;; context.  Specializing the readers is the whole compatibility surface: the
;;; legacy functions do everything else through the values they answer.

(defmethod eikonal.harness.goal.goal::%resolved ((service goal-service))
  (goal-service-resolved service))

(defmethod eikonal.harness.goal.goal::%runtime-states ((service goal-service))
  (goal-service-runtime-states service))

(defmethod eikonal.harness.goal.goal::%projection-handle ((service goal-service))
  (goal-service-projection-handle service))

(defmethod service-ctx ((service goal-service))
  "The registration context, so a legacy call keeps its effect on the tree.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot; that is what lets the legacy protocol,
which resolves its registries through SERVICE-CTX, run over a native instance."
  (goal-service-context service))
