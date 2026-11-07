;;;; authority.lisp --- execution-time authority checks for the model-facing goal tools
;;;;
;;;; Port of `goal/tool-goal/src/authority.ts'.  A state-changing goal call has to
;;;; be authenticated before it may touch the durable goal: the calling agent must
;;;; be the exact live registry instance running inside its active driver, the
;;;; session must have an open model turn, and the operation must originate either
;;;; in a human message a runtime root accepted or in the current goal's exact
;;;; admitted round.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The run record is a structure
;;;;     `GoalToolExecution' is a structural interface.  A `GOAL-TOOL-RUN' struct
;;;;     with read-only slots is the port's spelling for a value whose three
;;;;     members are fixed once authenticated, and the three exported readers are
;;;;     the three fields.
;;;;   The open-turn boundary is the projection's own NIL
;;;;     `boundary.openTurnStartSeq === null' reads `(NULL (GETF boundary
;;;;     :OPEN-TURN-START-SEQ))': the turn-boundary projection writes NIL for a
;;;;     closed turn and a sequence number — which may be zero — for an open one,
;;;;     so the test is on NIL rather than on falsiness.
;;;;   Event readers replace the discriminated union
;;;;     `event.data.source.kind === 'user'' reads the source plist's `:KIND'.
;;;;     The source keys are the ones the goal fold already fixes for a
;;;;     goal-sourced message: `:GOAL-ID', `:REVISION', `:ROUND'.

(in-package #:eikonal.harness.goal.tool-goal)

;;; ---------------------------------------------------------------------------
;;; What one authenticated call carries
;;; ---------------------------------------------------------------------------

(defstruct (goal-tool-run (:constructor %make-goal-tool-run (agent events open-turn-start-seq)))
  "One authenticated tool execution: the caller, its event cut, and its open turn.

EVENTS is the session's immutable event vector at the moment of the call, and
OPEN-TURN-START-SEQ is the sequence number of the turn the call runs inside."
  (agent nil :read-only t)
  (events nil :read-only t)
  (open-turn-start-seq 0 :read-only t))

(defun %agents (ctx)
  "The live agent registry CTX carries."
  (cordis:context-get ctx +agents-service-name+))

(defun %goal-service (ctx)
  "The live goal service CTX carries."
  (cordis:context-get ctx +goal-service-name+))

(defun %projections (ctx)
  "The live session-projection registry CTX carries."
  (cordis:context-get ctx +session-projections-service-name+))

;;; ---------------------------------------------------------------------------
;;; The open turn
;;; ---------------------------------------------------------------------------

(defun %open-turn-events (ctx agent)
  "AGENT's event cut and its open turn's start sequence number, or refuse.

A session with no `turnBoundary' state, or one whose boundary is closed, has no
open model turn, so there is no authority cut to read."
  (let ((events (session-events (agent-session agent)))
        ;; 0.2.1-rc.3: turn state belongs to the agent registry.
        (boundary (agent-registry-turn-boundary-of (%agents ctx) (agent-session agent))))
    (when (or (null boundary) (null (getf boundary :open-turn-start-seq)))
      (%refuse "goal tools require an open model turn" 'goal-tool-driver-required-error))
    (values events (getf boundary :open-turn-start-seq))))

(defun goal-tool-execution (ctx exec)
  "Authenticate EXEC's calling agent and resolve its driver boundary.

The agent must be the exact instance the registry holds under its id — a fresh
agent with the same id carries a different session — and it must be running with
itself as the current initiator."
  (let ((agent (getf exec :agent)))
    (unless agent
      (%refuse "goal tools require a calling agent" 'goal-tool-agent-required-error))
    (let ((registry (%agents ctx)))
      (unless (and (eq (agent-registry-get registry (agent-id agent)) agent)
                   (eq (agent-status agent) :running)
                   (eq (agent-registry-current-initiator registry) agent))
        (%refuse "goal tools require the exact live calling agent inside its active driver"
                 'goal-tool-driver-required-error)))
    (multiple-value-bind (events start) (%open-turn-events ctx agent)
      (%make-goal-tool-run agent events start))))

;;; ---------------------------------------------------------------------------
;;; The authority cut
;;; ---------------------------------------------------------------------------

(defun %some-open-turn-event-p (execution predicate)
  "Whether the captured open turn holds an event PREDICATE accepts.

The walk starts one past the open turn's `turn/start', so the boundary event
itself is never read, and stops before the turn's own end."
  (let ((events (goal-tool-run-events execution)))
    (loop for seq from (1+ (goal-tool-run-open-turn-start-seq execution))
            below (length events)
          when (funcall predicate (aref events seq))
            do (return t)
          finally (return nil))))

(defun %has-direct-human-input-p (ctx execution)
  "Whether host-attested human input appears in the current root-agent turn.

An omitted `followup()' / `steer()' source resolves to `user', so a non-human
producer must supply its own source rather than inherit this authority; only a
runtime root can carry it, because a subagent's turn is never the user's."
  (unless (member (goal-tool-run-agent execution) (agent-registry-roots (%agents ctx))
                  :test #'eq)
    (return-from %has-direct-human-input-p nil))
  (%some-open-turn-event-p
   execution
   (lambda (event)
     (and (eq (event-type event) :user/message)
          (eq (getf (message-source (user-message-event-message event)) :kind)
              :user)))))

(defun %is-matching-goal-round-p (execution goal)
  "Whether this turn is GOAL's exact admitted round."
  (%some-open-turn-event-p
   execution
   (lambda (event)
     (let ((source (message-source (user-message-event-message event))))
       (and (eq (event-type event) :user/message)
            (eq (getf source :kind) :goal)
            (equal (getf source :goal-id) (getf goal :id))
            (eql (getf source :revision) (getf goal :revision))
            (eql (getf source :round) (getf goal :rounds-started)))))))

(defun require-direct-human (ctx execution)
  "Require authority originating in a human message a runtime root accepted."
  (when (%has-direct-human-input-p ctx execution)
    (return-from require-direct-human nil))
  (%refuse "this goal operation requires a direct human turn on a top-level agent"))

(defun completion-authority (ctx execution)
  "Resolve completion authority from direct human input or the exact goal round.

Answers `(:KIND :DIRECT-HUMAN)' or `(:KIND :GOAL-ROUND :GOAL <view>)', where the
view is what tells the block-threshold check how many rounds the goal has run."
  (when (%has-direct-human-input-p ctx execution)
    (return-from completion-authority (list :kind :direct-human)))
  (let ((goal (goal-service-get (%goal-service ctx) (goal-tool-run-agent execution))))
    (when (and goal (%is-matching-goal-round-p execution goal))
      (return-from completion-authority (list :kind :goal-round :goal goal))))
  (%refuse "complete and blocked require a direct human turn or the current goal round"))
