;;;; index.lisp --- the same-session goal-round lifecycle driver
;;;;
;;;; Port of `goal/goal-round-driver/src/index.ts'.  One plugin over the public
;;;; agent, session, and goal services: after an admitted goal round converges it
;;;; reserves at most one next round, and it fences every race a competing prompt,
;;;; a host pause, a cancellation, or a durability checkpoint can open.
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
;;;;   The generator effect is a composite effect
;;;;     `ctx.effect(function*(){ …; yield cleanup })' is a plain execute function
;;;;     returning the cleanup disposer.  The listeners are registered first and
;;;;     the effect last, so the fiber runs the close before withdrawing the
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

(in-package #:eikonal.harness.goal.goal-round-driver)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defparameter +goal-round-driver-name+ "goal-round-driver"
  "The plugin's registered name.

A parameter rather than a constant: SBCL compares a string constant's new value
with the old one by EQL when it reloads a fasl, and two strings built from the
same text are never EQL, so a string constant cannot be reloaded.")

(defparameter +goal-round-driver-inject+
  (list +agents-service-name+ +goal-service-name+ +sessions-service-name+)
  "The services the plugin reads: the live agents it drives, the goal domain it
reserves rounds through, and the session store whose durability it checkpoints.

A list rather than a vector: the inject resolver reads a list as service names
and refuses anything else.  The order is the original's
`['agents', 'goals', 'sessions']'.")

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
;;; The plugin
;;; ---------------------------------------------------------------------------

(defplugin-class goal-round-driver () ()
  :inject +goal-round-driver-inject+)

(defmethod cordis:activate ((plugin goal-round-driver) scope)
  "Install automatic same-session continuation and its race fences.

The inject list makes activation conditional on the live agent registry, the goal
domain, and the session store, which are the three seams the driver fences."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (states (make-hash-table :test #'eq))
        (agents (context-get ctx +agents-service-name+))
        (goals (context-get ctx +goal-service-name+))
        (sessions (context-get ctx +sessions-service-name+)))
    (labels ((%warn (text)
               "Report one line through the plugin's logger."
               (logger-warn (context-logger ctx) "~a" text))
             (state-for (agent)
               "The scheduling state for AGENT, created on first touch."
               (or (gethash agent states)
                   (setf (gethash agent states) (make-driver-state agent))))
             (current-goal (state)
               "AGENT's goal, read only while the exact agent remains live."
               (let ((agent (driver-state-agent state)))
                 (when (eq (agent-registry-get agents (agent-id agent)) agent)
                   (goal-service-get goals agent))))
             (ready-to-drive (state)
               "Whether this exact lifecycle is quiescent with no competing prompt."
               (let ((agent (driver-state-agent state)))
                 (and (eq (fiber-state (context-fiber ctx)) :active)
                      (not (driver-state-stopping state))
                      (eq (agent-registry-get agents (agent-id agent)) agent)
                      (eq (agent-status agent) :idle)
                      (not (driver-state-competing-queued state)))))
             (ready-after-checkpoint (state)
               "Recheck every condition an awaited checkpoint may have changed."
               (and (ready-to-drive state)
                    (not (driver-state-needs-checkpoint state))))
             (disarm (state)
               "Remove automatic authority while preserving the durable phase."
               (let ((agent (driver-state-agent state)))
                 (handler-case
                     (let ((goal (current-goal state)))
                       (when (and goal (eq (getf goal :activation) :armed))
                         (goal-service-disarm goals agent)))
                   (error (condition)
                     (%warn (format nil "goal-round-driver: could not disarm agent \"~a\": ~a"
                                   (agent-id agent) (%render-thrown condition)))))))
             (restore-other-claimed (agent messages message-id)
               "Preserve claimed step context when this driver drops only its own round."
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
             (drive (state)
               "Process admitted work at quiescence, then reserve at most one next round."
               (let ((agent (driver-state-agent state)))
                 (unless (ready-to-drive state) (return-from drive nil))
                 (when (driver-state-needs-checkpoint state)
                   (setf (driver-state-needs-checkpoint state) nil)
                   (handler-case (session-store-flush sessions (agent-session agent))
                     (error (condition)
                       (%warn (format nil "goal-round-driver: durability checkpoint failed for agent \"~a\": ~a"
                                     (agent-id agent) (%render-thrown condition)))
                       (disarm state)
                       (return-from drive nil)))
                   (unless (ready-after-checkpoint state) (return-from drive nil)))
                 (let ((attempt (driver-state-attempt state)))
                   (when attempt
                     (setf (driver-state-attempt state) nil
                           (driver-state-needs-checkpoint state) t
                           (driver-state-requested state) t)
                     (return-from drive nil)))
                 (let ((goal (current-goal state)))
                   (when (or (null goal)
                             (not (eq (getf goal :phase) :active))
                             (not (eq (getf goal :activation) :armed)))
                     (return-from drive nil))
                   (when (>= (getf goal :rounds-started) (getf goal :max-goal-rounds))
                     (goal-service-block
                      goals agent (goal-ref goal)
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
                         (%warn (format nil "goal-round-driver: could not queue round ~a for agent \"~a\": ~a"
                                       round (agent-id agent) (%render-thrown condition)))
                         (let ((latest (current-goal state)))
                           (when (and latest
                                      (equal (getf latest :id) (getf goal :id))
                                      (eql (getf latest :revision) (getf goal :revision))
                                      (eq (getf latest :phase) :active)
                                      (eq (getf latest :activation) :armed))
                             (goal-service-block
                              goals agent (goal-ref latest)
                              (list :code "queue-failed"
                                    :message (format nil "Could not queue goal round ~a: ~a"
                                                     round (%render-thrown condition))))))))))))
             (request-drive (state)
               "Coalesce triggers onto one agent-local serialized driver."
               (when (driver-state-stopping state) (return-from request-drive nil))
               (setf (driver-state-requested state) t)
               (when (driver-state-running state) (return-from request-drive nil))
               (setf (driver-state-running state) t)
               (handler-case
                   (agent-registry-without-initiator
                    agents
                    (lambda ()
                      (loop while (and (driver-state-requested state)
                                       (not (driver-state-stopping state)))
                            do (setf (driver-state-requested state) nil)
                               (handler-case (drive state)
                                 (error (condition)
                                   (%warn (format nil "goal-round-driver: driver failed for agent \"~a\": ~a"
                                                 (agent-id (driver-state-agent state))
                                                 (%render-thrown condition)))
                                   (disarm state))))))
                 (error (condition)
                   (setf (driver-state-running state) nil)
                   (%warn (format nil "goal-round-driver: could not start driver for agent \"~a\": ~a"
                                 (agent-id (driver-state-agent state))
                                 (%render-thrown condition)))
                   (disarm state)
                   (return-from request-drive nil)))
               (setf (driver-state-running state) nil)
               (when (and (driver-state-requested state)
                          (not (driver-state-stopping state)))
                 (request-drive state)))
             (valid-reservation (state content source)
               "Fail closed unless the queued prompt still owns the exact live revision."
               (let ((attempt (driver-state-attempt state))
                     (goal (current-goal state)))
                 (and (eq (fiber-state (context-fiber ctx)) :active)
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
                      (eql (getf source :round) (1+ (getf goal :rounds-started)))))))
      ;; One composite effect keeps the step fence installed until this plugin's
      ;; own scheduling tasks settle.  It is registered after its listeners so the
      ;; fiber runs this close before withdrawing them.
      (context-on ctx 'agent/error
                  (lambda (payload)
                    (disarm (state-for (getf payload :agent)))))
      (context-on ctx 'agent/disposed
                  (lambda (payload)
                    (remhash (getf payload :agent) states)))
      (context-on ctx 'agent/created
                  (lambda (payload)
                    (let ((state (state-for (getf payload :agent))))
                      (setf (driver-state-attempt state) nil
                            (driver-state-competing-queued state) nil
                            (driver-state-needs-checkpoint state) nil))))
      (context-on ctx 'agent/status
                  (lambda (payload)
                    (let* ((agent (getf payload :agent))
                           (state (state-for agent)))
                      (when (eq (getf payload :status) :idle)
                        (setf (driver-state-competing-queued state) nil)
                        (let ((attempt (driver-state-attempt state))
                              (goal (current-goal state)))
                          ;; Fence the pause to the exact dropped attempt's ref.  A
                          ;; resume bumps the revision, so a host pause followed by
                          ;; an immediate resume (before the aborted turn converges
                          ;; to idle) must not re-pause the resumed goal.
                          (when (and attempt
                                     (or (member (round-attempt-phase attempt)
                                                 '(:queued :claimed))
                                         (round-attempt-cancelled attempt))
                                     goal
                                     (eq (getf goal :phase) :active)
                                     (eq (getf goal :activation) :armed)
                                     (equal (round-attempt-goal-id attempt)
                                            (getf goal :id))
                                     (eql (round-attempt-revision attempt)
                                          (getf goal :revision)))
                            (setf (driver-state-attempt state) nil)
                            (handler-case (goal-service-pause goals agent (goal-ref goal))
                              (error (condition)
                                (%warn (format nil "goal-round-driver: could not pause cancelled goal for agent \"~a\": ~a"
                                              (agent-id agent) (%render-thrown condition)))
                                (disarm state)))))
                        (request-drive state)))))
      (context-on ctx 'goal/changed
                  (lambda (payload)
                    (let* ((agent (getf payload :agent))
                           (change (getf payload :change))
                           (state (state-for agent)))
                      (setf (driver-state-needs-checkpoint state) t)
                      ;; A host-initiated pause stops goal execution: abort the live
                      ;; turn so the model cannot keep acting or resume in the same
                      ;; turn.  A model-initiated pause (update_goal inside its own
                      ;; turn) finishes normally.
                      (when (and (eq (getf change :operation) :pause)
                                 (eq (agent-status agent) :running)
                                 (not (eq (agent-registry-current-initiator agents) agent)))
                        (agent-cancel agent (list :kind :user) (list :keep-inbox t)))
                      (request-drive state))))
      (context-on ctx 'agent/inbox/inserted
                  (lambda (payload)
                    (let* ((agent (getf payload :agent))
                           (message (getf payload :message)))
                      (when (find (message-id message)
                                  (inbox-next-turn (agent-inbox agent))
                                  :key #'message-id :test #'equal)
                        (let* ((state (state-for agent))
                               (attempt (driver-state-attempt state)))
                          (unless (and attempt
                                       (%same-queued-p (message-content message)
                                                       (message-source message)
                                                       attempt))
                            (setf (driver-state-competing-queued state) t)
                            (when (and attempt
                                       (eq (round-attempt-phase attempt) :queued))
                              (setf (round-attempt-stale attempt) t))))))))
      (context-on ctx 'agent/inbox/claimed
                  (lambda (payload)
                    (let* ((agent (getf payload :agent))
                           (message (getf payload :message))
                           (state (state-for agent))
                           (attempt (driver-state-attempt state)))
                      (when (and attempt
                                 (%same-queued-p (message-content message)
                                                 (message-source message)
                                                 attempt))
                        (setf (round-attempt-phase attempt) :claimed)))))
      (context-on ctx 'agent/inbox/discarded
                  (lambda (payload)
                    (let* ((agent (getf payload :agent))
                           (message (getf payload :message))
                           (state (state-for agent))
                           (attempt (driver-state-attempt state)))
                      (when (and attempt
                                 (%same-queued-p (message-content message)
                                                 (message-source message)
                                                 attempt))
                        (setf (round-attempt-cancelled attempt) t)))))
      (context-on ctx 'session/event
                  (lambda (session event)
                    (let ((agent (agent-registry-get agents (session-id session))))
                      (when (and agent (eq (agent-session agent) session))
                        (let ((state (state-for agent)))
                          (case (event-type event)
                            (:user/message
                             (let ((attempt (driver-state-attempt state)))
                               (when (and attempt
                                          (equal (message-id
                                                  (user-message-event-message event))
                                                 (round-attempt-message-id attempt)))
                                 (setf (round-attempt-phase attempt) :admitted))))
                            (:turn/end
                             (let ((reason (turn-end-event-reason event))
                                   (attempt (driver-state-attempt state)))
                               (cond
                                 ((eq (getf reason :kind) :max-tokens) (disarm state))
                                 ((not (eq (getf reason :kind) :aborted)) nil)
                                 ((and attempt
                                       (member (round-attempt-phase attempt)
                                               '(:claimed :admitted)))
                                  (setf (round-attempt-cancelled attempt) t))
                                 (t (disarm state)))))
                            (t nil)))))))
      (context-on ctx 'agent/pre-step
                  (lambda (payload next)
                    (let* ((agent (getf payload :agent))
                           (messages (getf payload :messages))
                           (signal (getf payload :signal))
                           (submitted (find-if (lambda (message)
                                                 (%is-goal-round-source-p
                                                  (message-source message)))
                                               (coerce messages 'list))))
                      (if (null submitted)
                          (funcall next)
                          (let ((content (message-content submitted))
                                (source (message-source submitted))
                                (state (state-for agent))
                                (valid nil))
                            (handler-case (setf valid (valid-reservation state content source))
                              (error (condition)
                                (%warn (format nil "goal-round-driver: pre-step check failed for agent \"~a\": ~a"
                                              (agent-id agent) (%render-thrown condition)))
                                (disarm state)))
                            (if (not valid)
                                (progn
                                  (let ((attempt (driver-state-attempt state)))
                                    (when (and attempt (%same-round-p source attempt))
                                      (setf (round-attempt-stale attempt) t)
                                      (setf (driver-state-attempt state) nil)))
                                  (restore-other-claimed agent messages (message-id submitted))
                                  (request-drive state)
                                  (list :kind :reject))
                                (let ((decision nil))
                                  (handler-case (setf decision (funcall next))
                                    (error (condition)
                                      (if (abort-signal-aborted-p signal)
                                          (error condition)
                                          ;; A throwing downstream hook drops the
                                          ;; whole step proposal.  Clear the
                                          ;; reservation before the balanced
                                          ;; no-step turn returns to idle so the
                                          ;; next drive pass can reschedule.
                                          (progn
                                            (setf (driver-state-attempt state) nil)
                                            (request-drive state)
                                            (error condition)))))
                                  (cond
                                    ((abort-signal-aborted-p signal)
                                     (when (eq (getf decision :kind) :enter)
                                       (restore-other-claimed
                                        agent (getf decision :messages)
                                        (message-id submitted)))
                                     decision)
                                    ((eq (getf decision :kind) :reject)
                                     (setf (driver-state-attempt state) nil)
                                     (let ((goal (current-goal state)))
                                       (when (and goal
                                                  (equal (getf goal :id)
                                                         (getf source :goal-id))
                                                  (eql (getf goal :revision)
                                                       (getf source :revision))
                                                  (eq (getf goal :phase) :active)
                                                  (eq (getf goal :activation) :armed))
                                         (goal-service-block
                                          goals agent (goal-ref goal)
                                          (list :code "prompt-rejected"
                                                :message "Goal round was rejected before entering its step."))))
                                     decision)
                                    (t
                                     (handler-case
                                         (setf valid (valid-reservation state content source))
                                       (error (condition)
                                         (%warn (format nil "goal-round-driver: post-decision check failed for agent \"~a\": ~a"
                                                       (agent-id agent)
                                                       (%render-thrown condition)))
                                         (disarm state)
                                         (setf valid nil)))
                                     (if (not valid)
                                         (progn
                                           (setf (driver-state-attempt state) nil)
                                           (restore-other-claimed
                                            agent (getf decision :messages)
                                            (message-id submitted))
                                           (request-drive state)
                                           (list :kind :reject))
                                         (append decision
                                                 (list :starts-request-series t))))))))))))
      (context-effect
       ctx
       (lambda ()
         ;; Yielded after listener registration, so this close runs first.
         (maphash
          (lambda (agent state)
            (setf (driver-state-stopping state) t)
            (disarm state)
            (let ((attempt (driver-state-attempt state)))
              (when attempt
                (setf (round-attempt-stale attempt) t)
                (when (eq (agent-status agent) :running)
                  (agent-cancel agent (list :kind :parent))))))
          states)
         (clrhash states)
         nil)
       "goal-round-driver lifecycle")
      ;; Loading a lifecycle driver over existing agents never inherits hidden
      ;; automatic authority from an earlier producer instance.
      (dolist (agent (agent-registry-list agents))
        (disarm (state-for agent)))
      nil)))
