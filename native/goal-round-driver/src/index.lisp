;;;; index.lisp --- the same-session goal-round lifecycle driver
;;;;
;;;; Port of `goal/goal-round-driver/src/index.ts'.  One native service over the
;;;; public agent, session, and goal services: after an admitted goal round
;;;; converges it reserves at most one next round, and it fences every race a
;;;; competing prompt, a host pause, a cancellation, or a durability checkpoint
;;;; can open.
;;;;
;;;; The P3 migration moved the composition out of the body: the agent registry,
;;;; the goal service, the session store, the listener capability, and the logger
;;;; are constructor arguments, and ACTIVATE retains every disposer so DEACTIVATE
;;;; can withdraw them in reverse.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A driver's run is a boolean, and retirement is a tail check
;;;;     `state.run' is a `Promise<void>' and `run.then(retire, …)' re-triggers a
;;;;     drive that was requested while the task settled.  A synchronous driver
;;;;     has no outstanding promise, so `RUNNING' is a boolean set before the loop
;;;;     and cleared after it, and the requested flag is re-read at the end.  One
;;;;     consequence: a trigger that lands DURING the loop is coalesced into the
;;;;     same loop instead of starting a second task, which is the observable
;;;;     behaviour the original's `state.run !== undefined' guard produces for a
;;;;     trigger that lands after the synchronous prefix of its async body.
;;;;   The generator effect is a retained teardown disposer
;;;;     `ctx.effect(function*(){ …; yield cleanup })' is the service's last
;;;;     retained disposer.  The listeners are registered first and the teardown
;;;;     last, so DEACTIVATE's reverse walk runs the close before withdrawing the
;;;;     listeners — the order the original's yielded-after-registration close has.
;;;;   `Promise.allSettled' has no counterpart
;;;;     The teardown awaits the outstanding runs so a close cannot race a live
;;;;     task.  A synchronous port has finished every run before a teardown can
;;;;     begin, so the collection is gone and the cancel-and-stale walk remains.
;;;;   `isDeepStrictEqual' is DEEP-EQUAL-JSON
;;;;     The queued-record comparison is over JSON data, which is what
;;;;     EIKONAL.HARNESS.UTIL.VALUES compares.
;;;;   `value instanceof Error ? value.message : String(value)' is PRINC-TO-STRING
;;;;     A condition prints as its report, which is the message a caller logs.
;;;;   `isGoalRoundSource' guards the round with a positivity test
;;;;     `source.round > 0' on `undefined' is `false' in JavaScript; here the round
;;;;     must be an integer before the comparison, so a source that omits it is
;;;;     merely not a goal-round source rather than an error.

(in-package #:eikonal.harness.native.goal-round-driver)

;;; ---------------------------------------------------------------------------
;;; Scheduling state
;;; ---------------------------------------------------------------------------

(defstruct (round-attempt
            (:constructor make-round-attempt
                (&key goal-id revision round message-id content phase cancelled stale)))
  "One queued, claimed, or admitted goal message retained until whole-agent quiescence.

The reserved identity is the (GOAL-ID, REVISION, ROUND) triple a later source is
compared against, and the content is retained so a competing prompt with the same
identity but different text is still told apart."
  (goal-id nil)
  (revision nil)
  (round nil)
  (message-id nil)
  (content nil)
  (phase :queued)
  (cancelled nil)
  (stale nil))

(defstruct (driver-state (:constructor make-driver-state (agent)))
  "Serialized process-local scheduling state for one exact agent lifecycle."
  (agent nil)
  (attempt nil)
  (competing-queued nil)
  (needs-checkpoint nil)
  (requested nil)
  (running nil)
  (stopping nil))

;;; ---------------------------------------------------------------------------
;;; Reading message sources and goals
;;; ---------------------------------------------------------------------------

(defun %is-goal-round-source-p (source)
  "Whether SOURCE identifies an automatic, positive-numbered goal round."
  (and (eq (getf source :kind) :goal)
       (let ((round (getf source :round)))
         (and (integerp round) (plusp round)))))

(defun %same-round-p (source attempt)
  "Whether SOURCE names ATTEMPT's reserved identity."
  (and (equal (getf source :goal-id) (round-attempt-goal-id attempt))
       (eql (getf source :revision) (round-attempt-revision attempt))
       (eql (getf source :round) (round-attempt-round attempt))))

(defun %same-queued-p (content source attempt)
  "Whether the complete queued record CONTENT/SOURCE is ATTEMPT's reservation."
  (and (%is-goal-round-source-p source)
       (%same-round-p source attempt)
       (deep-equal-json content (round-attempt-content attempt))))

(defun goal-ref (goal)
  "GOAL's exact current compare-and-set ref."
  (list :id (getf goal :id) :revision (getf goal :revision)))

(defun %render-thrown (value)
  "VALUE as the human-readable account a log line carries."
  (princ-to-string value))

;;; ---------------------------------------------------------------------------
;;; The driver object
;;; ---------------------------------------------------------------------------
;;;
;;; Activation used to be one 398-line method whose LABELS closures captured a
;;; dozen locals.  The service and the per-agent table are now a GOAL-DRIVER, and
;;; each scheduling decision is a named function over it, so a REPL can call one
;;; transition without activating the whole service.

(defclass goal-driver ()
  ((service :initarg :service :reader driver-service)
   ;; AGENT -> DRIVER-STATE, eq because the exact lifecycle object is the key.
   (states :initarg :states :reader driver-states))
  (:documentation
   "The live scheduling state of one goal-round-driver service activation.

STATES holds one DRIVER-STATE per exact agent lifecycle.  The injected services
are read from SERVICE, which is the object that owns this run's lifetime."))

(defun driver-agents (driver)
  "The agent registry DRIVER drives."
  (goal-round-driver-service-agents (driver-service driver)))

(defun driver-goals (driver)
  "The goal service DRIVER reserves rounds through."
  (goal-round-driver-service-goals (driver-service driver)))

(defun driver-sessions (driver)
  "The session store DRIVER checkpoints."
  (goal-round-driver-service-sessions (driver-service driver)))

(defun driver-warn (driver text)
  "Report TEXT through the service's logger."
  (logger-warn (goal-round-driver-service-logger (driver-service driver)) "~a" text))

(defun driver-state-for (driver agent)
  "DRIVER's scheduling state for AGENT, created on first touch."
  (or (gethash agent (driver-states driver))
      (setf (gethash agent (driver-states driver))
            (make-driver-state agent))))

(defun driver-current-goal (driver state)
  "AGENT's goal, read only while the exact agent remains live."
  (let ((agent (driver-state-agent state)))
    (when (eq (agent-registry-get (driver-agents driver) (agent-id agent)) agent)
      (goal-service-get (driver-goals driver) agent))))

(defun driver-ready-p (driver state)
  "Whether this exact lifecycle is quiescent with no competing prompt."
  (let ((agent (driver-state-agent state))
        (service (driver-service driver)))
    (and (service-active-p service)
         (not (goal-round-driver-service-stopping service))
         (not (driver-state-stopping state))
         (eq (agent-registry-get (driver-agents driver) (agent-id agent)) agent)
         (eq (agent-status agent) :idle)
         (not (driver-state-competing-queued state)))))

(defun driver-ready-after-checkpoint-p (driver state)
  "Recheck every condition an awaited checkpoint may have changed."
  (and (driver-ready-p driver state)
       (not (driver-state-needs-checkpoint state))))

(defun driver-disarm (driver state)
  "Remove automatic authority while preserving the durable phase."
  (let ((agent (driver-state-agent state)))
    (handler-case
        (let ((goal (driver-current-goal driver state)))
          (when (and goal (eq (getf goal :activation) :armed))
            (goal-service-disarm (driver-goals driver) agent)))
      (error (condition)
        (driver-warn driver
                     (format nil "goal-round-driver: could not disarm agent \"~a\": ~a"
                             (agent-id agent) (%render-thrown condition)))))))

(defun driver-restore-other-claimed (driver agent messages message-id)
  "Preserve claimed step context when this driver drops only its own round."
  (declare (ignore driver))
  (let ((inbox (agent-inbox agent)))
    (dolist (message (reverse (coerce messages 'list)))
      (let ((source (message-source message)))
        (when (and (not (equal (message-id message) message-id))
                   (not (and (eq (getf source :kind) :goal)
                             (eql (getf source :round) 0))))
          (let ((id (message-id message)))
            (unless (or (find id (inbox-next-step inbox)
                              :key #'message-id :test #'equal)
                        (find id (inbox-next-turn inbox)
                              :key #'message-id :test #'equal))
              (inbox-prepend inbox :next-step message))))))))

(defun driver-drive (driver state)
  "Process admitted work at quiescence, then reserve at most one next round."
  (block drive
    (let ((agent (driver-state-agent state)))
      (unless (driver-ready-p driver state) (return-from drive nil))
      (when (driver-state-needs-checkpoint state)
        (setf (driver-state-needs-checkpoint state) nil)
        (handler-case (session-store-flush (driver-sessions driver)
                                          (agent-session agent))
          (error (condition)
            (driver-warn driver
                         (format nil "goal-round-driver: durability checkpoint failed for agent \"~a\": ~a"
                                 (agent-id agent) (%render-thrown condition)))
            (driver-disarm driver state)
            (return-from drive nil)))
        (unless (driver-ready-after-checkpoint-p driver state)
          (return-from drive nil)))
      (let ((attempt (driver-state-attempt state)))
        (when attempt
          (setf (driver-state-attempt state) nil
                (driver-state-needs-checkpoint state) t
                (driver-state-requested state) t)
          (return-from drive nil)))
      (let ((goal (driver-current-goal driver state)))
        (when (or (null goal)
                  (not (eq (getf goal :phase) :active))
                  (not (eq (getf goal :activation) :armed)))
          (return-from drive nil))
        (when (>= (getf goal :rounds-started) (getf goal :max-goal-rounds))
          (goal-service-block
           (driver-goals driver) agent (goal-ref goal)
           (list :code "round-limit"
                 :message (format nil "Goal reached its configured limit of ~a rounds."
                                  (getf goal :max-goal-rounds))))
          (return-from drive nil))
        (let* ((round (1+ (getf goal :rounds-started)))
               (content (render-goal-round-prompt goal round))
               (message (create-user-message
                         content
                         (list :kind :goal
                               :goal-id (getf goal :id)
                               :revision (getf goal :revision)
                               :round round))))
          (setf (driver-state-attempt state)
                (make-round-attempt
                 :goal-id (getf goal :id)
                 :revision (getf goal :revision)
                 :round round
                 :message-id (message-id message)
                 :content content
                 :phase :queued))
          (handler-case (agent-followup agent message)
            (error (condition)
              (setf (driver-state-attempt state) nil)
              (driver-warn driver
                           (format nil "goal-round-driver: could not queue round ~a for agent \"~a\": ~a"
                                   round (agent-id agent) (%render-thrown condition)))
              (let ((latest (driver-current-goal driver state)))
                (when (and latest
                           (equal (getf latest :id) (getf goal :id))
                           (eql (getf latest :revision) (getf goal :revision))
                           (eq (getf latest :phase) :active)
                           (eq (getf latest :activation) :armed))
                  (goal-service-block
                   (driver-goals driver) agent (goal-ref latest)
                   (list :code "queue-failed"
                         :message (format nil "Could not queue goal round ~a: ~a"
                                          round (%render-thrown condition)))))))))))))

(defun driver-request (driver state)
  "Coalesce triggers onto one agent-local serialized driver."
  (block request-drive
    (when (driver-state-stopping state) (return-from request-drive nil))
    (setf (driver-state-requested state) t)
    (when (driver-state-running state) (return-from request-drive nil))
    (setf (driver-state-running state) t)
    (handler-case
        (agent-registry-without-initiator
         (driver-agents driver)
         (lambda ()
           (loop while (and (driver-state-requested state)
                            (not (driver-state-stopping state)))
                 do (setf (driver-state-requested state) nil)
                    (handler-case (driver-drive driver state)
                      (error (condition)
                        (driver-warn driver
                                     (format nil "goal-round-driver: driver failed for agent \"~a\": ~a"
                                             (agent-id (driver-state-agent state))
                                             (%render-thrown condition)))
                        (driver-disarm driver state))))))
      (error (condition)
        (setf (driver-state-running state) nil)
        (driver-warn driver
                     (format nil "goal-round-driver: could not start driver for agent \"~a\": ~a"
                             (agent-id (driver-state-agent state))
                             (%render-thrown condition)))
        (driver-disarm driver state)
        (return-from request-drive nil)))
    (setf (driver-state-running state) nil)
    (when (and (driver-state-requested state)
               (not (driver-state-stopping state)))
      (driver-request driver state))))

(defun driver-valid-reservation-p (driver state content source)
  "Fail closed unless the queued prompt still owns the exact live revision."
  (let ((attempt (driver-state-attempt state))
        (goal (driver-current-goal driver state)))
    (and (service-active-p (driver-service driver))
         (not (goal-round-driver-service-stopping (driver-service driver)))
         (not (driver-state-stopping state))
         attempt
         (eq (round-attempt-phase attempt) :claimed)
         (not (round-attempt-stale attempt))
         (%same-queued-p content source attempt)
         goal
         (equal (getf goal :id) (getf source :goal-id))
         (eql (getf goal :revision) (getf source :revision))
         (eq (getf goal :phase) :active)
         (eq (getf goal :activation) :armed)
         (eql (getf source :round) (1+ (getf goal :rounds-started))))))

;;; ---------------------------------------------------------------------------
;;; The listeners
;;; ---------------------------------------------------------------------------

(defun driver-on-agent-error (driver payload)
  (driver-disarm driver (driver-state-for driver (getf payload :agent))))

(defun driver-on-agent-disposed (driver payload)
  (remhash (getf payload :agent) (driver-states driver)))

(defun driver-on-agent-created (driver payload)
  (let ((state (driver-state-for driver (getf payload :agent))))
    (setf (driver-state-attempt state) nil
          (driver-state-competing-queued state) nil
          (driver-state-needs-checkpoint state) nil)))

(defun driver-on-agent-status (driver payload)
  (let* ((agent (getf payload :agent))
         (state (driver-state-for driver agent)))
    (when (eq (getf payload :status) :idle)
      (setf (driver-state-competing-queued state) nil)
      (let ((attempt (driver-state-attempt state))
            (goal (driver-current-goal driver state)))
        ;; Fence the pause to the exact dropped attempt's ref.  A resume bumps the
        ;; revision, so a host pause followed by an immediate resume (before the
        ;; aborted turn converges to idle) must not re-pause the resumed goal.
        (when (and attempt
                   (or (member (round-attempt-phase attempt)
                               '(:queued :claimed))
                       (round-attempt-cancelled attempt))
                   goal
                   (eq (getf goal :phase) :active)
                   (eq (getf goal :activation) :armed)
                   (equal (round-attempt-goal-id attempt) (getf goal :id))
                   (eql (round-attempt-revision attempt) (getf goal :revision)))
          (setf (driver-state-attempt state) nil)
          (handler-case (goal-service-pause (driver-goals driver) agent (goal-ref goal))
            (error (condition)
              (driver-warn driver
                           (format nil "goal-round-driver: could not pause cancelled goal for agent \"~a\": ~a"
                                   (agent-id agent) (%render-thrown condition)))
              (driver-disarm driver state)))))
      (driver-request driver state))))

(defun driver-on-goal-changed (driver payload)
  (let* ((agent (getf payload :agent))
         (change (getf payload :change))
         (state (driver-state-for driver agent)))
    (setf (driver-state-needs-checkpoint state) t)
    ;; A host-initiated pause stops goal execution: abort the live turn so the
    ;; model cannot keep acting or resume in the same turn.  A model-initiated
    ;; pause (update_goal inside its own turn) finishes normally.
    (when (and (eq (getf change :operation) :pause)
               (eq (agent-status agent) :running)
               (not (eq (agent-registry-current-initiator (driver-agents driver))
                        agent)))
      (agent-cancel agent (list :kind :user) (list :keep-inbox t)))
    (driver-request driver state)))

(defun driver-on-inbox-inserted (driver payload)
  (let* ((agent (getf payload :agent))
         (message (getf payload :message)))
    (when (find (message-id message)
                (inbox-next-turn (agent-inbox agent))
                :key #'message-id :test #'equal)
      (let* ((state (driver-state-for driver agent))
             (attempt (driver-state-attempt state)))
        (unless (and attempt
                     (%same-queued-p (message-content message)
                                     (message-source message)
                                     attempt))
          (setf (driver-state-competing-queued state) t)
          (when (and attempt
                     (eq (round-attempt-phase attempt) :queued))
            (setf (round-attempt-stale attempt) t)))))))

(defun driver-on-inbox-claimed (driver payload)
  (let* ((agent (getf payload :agent))
         (message (getf payload :message))
         (state (driver-state-for driver agent))
         (attempt (driver-state-attempt state)))
    (when (and attempt
               (%same-queued-p (message-content message)
                               (message-source message)
                               attempt))
      (setf (round-attempt-phase attempt) :claimed))))

(defun driver-on-inbox-discarded (driver payload)
  (let* ((agent (getf payload :agent))
         (message (getf payload :message))
         (state (driver-state-for driver agent))
         (attempt (driver-state-attempt state)))
    (when (and attempt
               (%same-queued-p (message-content message)
                               (message-source message)
                               attempt))
      (setf (round-attempt-cancelled attempt) t))))

(defun driver-on-session-event (driver session event)
  (let ((agent (agent-registry-get (driver-agents driver) (session-id session))))
    (when (and agent (eq (agent-session agent) session))
      (let ((state (driver-state-for driver agent)))
        (case (event-type event)
          (:user/message
           (let ((attempt (driver-state-attempt state)))
             (when (and attempt
                        (equal (message-id (event-message event))
                               (round-attempt-message-id attempt)))
               (setf (round-attempt-phase attempt) :admitted))))
          (:turn/end
           (let ((reason (turn-end-event-reason event))
                 (attempt (driver-state-attempt state)))
             (cond
               ((eq (getf reason :kind) :max-tokens) (driver-disarm driver state))
               ((not (eq (getf reason :kind) :aborted)) nil)
               ((and attempt
                     (member (round-attempt-phase attempt)
                             '(:claimed :admitted)))
                (setf (round-attempt-cancelled attempt) t))
               (t (driver-disarm driver state)))))
          (t nil))))))

(defun driver-pre-step (driver payload next)
  (let* ((agent (getf payload :agent))
         (messages (getf payload :messages))
         (signal (getf payload :signal))
         (submitted (find-if (lambda (message)
                               (%is-goal-round-source-p (message-source message)))
                             (coerce messages 'list))))
    (if (null submitted)
        (funcall next)
        (let ((content (message-content submitted))
              (source (message-source submitted))
              (state (driver-state-for driver agent))
              (valid nil))
          (handler-case (setf valid (driver-valid-reservation-p driver state content source))
            (error (condition)
              (driver-warn driver
                           (format nil "goal-round-driver: pre-step check failed for agent \"~a\": ~a"
                                   (agent-id agent) (%render-thrown condition)))
              (driver-disarm driver state)))
          (if (not valid)
              (progn
                (let ((attempt (driver-state-attempt state)))
                  (when (and attempt (%same-round-p source attempt))
                    (setf (round-attempt-stale attempt) t)
                    (setf (driver-state-attempt state) nil)))
                (driver-restore-other-claimed driver agent messages (message-id submitted))
                (driver-request driver state)
                (list :kind :reject))
              (let ((decision nil))
                (handler-case (setf decision (funcall next))
                  (error (condition)
                    (if (abort-signal-aborted-p signal)
                        (error condition)
                        ;; A throwing downstream hook drops the whole step
                        ;; proposal.  Clear the reservation before the balanced
                        ;; no-step turn returns to idle so the next drive pass can
                        ;; reschedule.
                        (progn
                          (setf (driver-state-attempt state) nil)
                          (driver-request driver state)
                          (error condition)))))
                (cond
                  ((abort-signal-aborted-p signal)
                   (when (eq (getf decision :kind) :enter)
                     (driver-restore-other-claimed
                      driver agent (getf decision :messages) (message-id submitted)))
                   decision)
                  ((eq (getf decision :kind) :reject)
                   (setf (driver-state-attempt state) nil)
                   (let ((goal (driver-current-goal driver state)))
                     (when (and goal
                                (equal (getf goal :id) (getf source :goal-id))
                                (eql (getf goal :revision) (getf source :revision))
                                (eq (getf goal :phase) :active)
                                (eq (getf goal :activation) :armed))
                       (goal-service-block
                        (driver-goals driver) agent (goal-ref goal)
                        (list :code "prompt-rejected"
                              :message "Goal round was rejected before entering its step."))))
                   decision)
                  (t
                   (handler-case
                       (setf valid (driver-valid-reservation-p driver state content source))
                     (error (condition)
                       (driver-warn driver
                                    (format nil "goal-round-driver: post-decision check failed for agent \"~a\": ~a"
                                            (agent-id agent) (%render-thrown condition)))
                       (driver-disarm driver state)
                       (setf valid nil)))
                   (if (not valid)
                       (progn
                         (setf (driver-state-attempt state) nil)
                         (driver-restore-other-claimed
                          driver agent (getf decision :messages) (message-id submitted))
                         (driver-request driver state)
                         (list :kind :reject))
                       (append decision
                               (list :starts-request-series t)))))))))))

;;; ---------------------------------------------------------------------------
;;; Activation
;;; ---------------------------------------------------------------------------

(defun %register (service name handler)
  "Register HANDLER on NAME through the listener capability and retain its disposer.

Disposers are appended in registration order, so DEACTIVATE's reverse walk
withdraws the listeners in the reverse of the order that installed them."
  (setf (goal-round-driver-service-disposers service)
        (append (goal-round-driver-service-disposers service)
                (list (funcall (goal-round-driver-service-on service) name handler)))))

(defun %shutdown (service)
  "Mark every agent's scheduling state stopping and drop the retained attempts.

This is the original's composite-effect close: it runs before the listeners are
withdrawn, so a callback that a waterfall captured before disposal still meets a
service that refuses to drive.  Answers NIL, which is what a disposer returns."
  (setf (goal-round-driver-service-stopping service) t)
  (let ((driver (goal-round-driver-service-driver service)))
    (when driver
      (maphash
       (lambda (agent state)
         (setf (driver-state-stopping state) t)
         (driver-disarm driver state)
         (let ((attempt (driver-state-attempt state)))
           (when attempt
             (setf (round-attempt-stale attempt) t)
             (when (eq (agent-status agent) :running)
               (agent-cancel agent (list :kind :parent))))))
       (driver-states driver))
      (clrhash (driver-states driver))
      (setf (goal-round-driver-service-driver service) nil))
  nil))

(defun %install (service)
  "Install automatic same-session continuation and its race fences.

The listeners are registered first and the teardown last, so DEACTIVATE's reverse
walk runs the teardown before withdrawing them — the order the original's
yielded-after-registration close had.  Loading a lifecycle service over existing
agents never inherits hidden automatic authority from an earlier producer."
  (setf (goal-round-driver-service-disposers service) '())
  (let ((driver (make-instance 'goal-driver
                               :service service
                               :states (make-hash-table :test #'eq))))
    (setf (goal-round-driver-service-driver service) driver)
    (%register service 'agent/error
               (lambda (payload) (driver-on-agent-error driver payload)))
    (%register service 'agent/disposed
               (lambda (payload) (driver-on-agent-disposed driver payload)))
    (%register service 'agent/created
               (lambda (payload) (driver-on-agent-created driver payload)))
    (%register service 'agent/status
               (lambda (payload) (driver-on-agent-status driver payload)))
    (%register service 'goal/changed
               (lambda (payload) (driver-on-goal-changed driver payload)))
    (%register service 'agent/inbox/inserted
               (lambda (payload) (driver-on-inbox-inserted driver payload)))
    (%register service 'agent/inbox/claimed
               (lambda (payload) (driver-on-inbox-claimed driver payload)))
    (%register service 'agent/inbox/discarded
               (lambda (payload) (driver-on-inbox-discarded driver payload)))
    (%register service 'session/event
               (lambda (session event)
                 (driver-on-session-event driver session event)))
    (%register service 'agent/pre-step
               (lambda (payload next) (driver-pre-step driver payload next)))
    (setf (goal-round-driver-service-disposers service)
          (append (goal-round-driver-service-disposers service)
                  (list (lambda () (%shutdown service)))))
    (dolist (agent (agent-registry-list (goal-round-driver-service-agents service)))
      (driver-disarm driver (driver-state-for driver agent)))
    service))

(define-service goal-round-driver-service
    (:documentation
     "The same-session goal-round lifecycle driver.

AGENTS is the agent registry whose quiescent lifecycles it drives, GOALS the goal
domain it reserves rounds through, and SESSIONS the session store whose durability
it checkpoints.  ON is the host listener capability, so this system names no
Cordis context; LOGGER carries the driver's warnings, and CONFIGURATION is the
row's own configuration.  ACTIVATE installs the listeners and the teardown and
keeps every disposer; DEACTIVATE withdraws them in reverse order.")
  ((agents :initarg :agents :reader goal-round-driver-service-agents)
   (goals :initarg :goals :reader goal-round-driver-service-goals)
   (sessions :initarg :sessions :reader goal-round-driver-service-sessions)
   (on :initarg :on :reader goal-round-driver-service-on)
   (logger :initarg :logger :reader goal-round-driver-service-logger)
   (configuration :initarg :configuration :initform nil
                  :reader goal-round-driver-service-configuration)
   (driver :initform nil :accessor goal-round-driver-service-driver)
   (stopping :initform nil :accessor goal-round-driver-service-stopping)
   (disposers :initform '() :accessor goal-round-driver-service-disposers)))

(defmethod activate ((service goal-round-driver-service))
  "Install automatic same-session continuation and its race fences.

A failure part-way through the installation withdraws whatever listeners landed,
so a refused activation leaves no half-registered driver behind."
  (setf (goal-round-driver-service-stopping service) nil
        (goal-round-driver-service-driver service) nil)
  (let ((complete nil))
    (unwind-protect
         (progn
           (%install service)
           (setf complete t)
           service)
      (unless complete
        (dolist (dispose (reverse (goal-round-driver-service-disposers service)))
          (funcall dispose))
        (setf (goal-round-driver-service-disposers service) '()
              (goal-round-driver-service-driver service) nil)))))

(defmethod deactivate ((service goal-round-driver-service))
  (dolist (dispose (reverse (goal-round-driver-service-disposers service)))
    (funcall dispose))
  (setf (goal-round-driver-service-disposers service) '())
  (values))
