;;;; turn.lisp --- one agent, one turn, and the transcript it appended
;;;;
;;;; The embedding surface both profile drivers share.  A host that lives in the
;;;; same image (an editor's chat panel, a notebook cell) owns a tree booted from
;;;; BOOT/MINIMAL or BOOT/STANDARD-DRIVER and drives turns through this system;
;;;; any process host uses the same functions, so a surface and the wire cannot
;;;; disagree about what "one turn" means.
;;;;
;;;; Divergences: docs/PORT-DIFF.md §3 boot.turn (why, not how).

(in-package #:eikonal.harness.boot.turn)

;;; ---------------------------------------------------------------------------
;;; The main agent's preset
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.closed-set:define-closed-set +agent-preset-keys+ agent-preset-key-p
  (:id :provider :model :reasoning-effort :max-tokens))

(defun normalize-agent-preset (preset config)
  "PRESET validated and merged over CONFIG, answering `(:options … :meta … :id …)'.

A preset is a keyword plist — the same shape the rest of this port uses for structured values —
and every key it may state is closed: `:id` names the preset (recorded on the session as
`:agent-preset', which is what a reader asks to learn how an agent was created), `:provider' and
`:model' override the deployment's route, and `:reasoning-effort' / `:max-tokens' travel to the
agent loop, which already validates the token cap.

An unknown key is refused rather than ignored: a caller that writes `:temprature' must find out
here, not by observing that the model ignored its choice.  A NIL preset answers exactly what the
driver passed before presets existed, so an unpresetted caller is unchanged."
  (let ((id (getf preset :id)))
    (dolist (key (loop for (key nil) on preset by #'cddr collect key))
      (unless (agent-preset-key-p key)
        (error "agent preset key ~s is not one of ~s" key +agent-preset-keys+)))
    (when preset
      (unless (and (stringp id) (plusp (length id)))
        (error "an agent preset must state a non-empty :id string")))
    (append
     (list :id id
           :meta (when preset (list :agent-preset id))
           :options (append (list :provider (if (member :provider preset)
                                               (getf preset :provider)
                                               (config-option config :provider))
                                  :model (if (member :model preset)
                                             (getf preset :model)
                                             (config-option config :model)))
                            (loop for key in '(:reasoning-effort :max-tokens)
                                  when (member key preset)
                                    append (list key (getf preset key))))))))

;;; ---------------------------------------------------------------------------
;;; One agent
;;; ---------------------------------------------------------------------------

(defun create-agent (ctx config cwd &optional id &key preset)
  "Create one agent under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE).

CONFIG supplies the deployment's provider route and model; CWD, when stated, becomes the
session's working directory.  ID defaults to a fresh `session-<uuid>', and it is answered because
it is the name a caller resumes the session by.  DISPOSE tears the agent down — cancels it,
closes its durable session handle, and unregisters it — so a host that keeps the agent's
identity for later resume (an editor's chat record) can release it without disposing the tree.

PRESET, when stated, is the main agent's preset plist (see NORMALIZE-AGENT-PRESET): its route
overrides CONFIG and its `:id' is recorded on the session, so a caller can ask which preset an
agent was created with instead of inferring it from the model that answered.

When the deployment mounts the `agentPresets' registry, the new Agent joins the preset's live
composition before publication — the row set is what provides its tools and persona, so joining
after the first turn began would hand that turn the host tree's base tools instead.  A deployment
without the registry (the minimal tree) keeps the preset's route-and-identity meaning."
  (let* ((service (host:context-get ctx +agent-loop-service-name+))
         (id (or id (format nil "session-~a" (eikonal.harness.util.crypto:random-uuid))))
         (normalized (normalize-agent-preset preset config))
         (meta (append (getf normalized :meta)
                       (when cwd (list :cwd cwd))))
         (presets (host:context-get
                   ctx eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+
                   :strict nil))
         (handle
           (eikonal.harness.native.agent:agent-factory-create-agent
            service ctx
            (list :session-id id
                  :agent-options (getf normalized :options)
                  :meta meta
                  :setup (when presets
                           (lambda (agent-ctx agent)
                             (declare (ignore agent))
                             (eikonal.harness.native.agent-preset-registry:agent-preset-registry-mount
                              presets agent-ctx (getf preset :id))
                             ;; The publish path calls a non-NIL setup return value as the
                             ;; commit thunk; MOUNT answers the preset id string.
                             nil))))))
    (values (getf handle :agent) id (getf handle :dispose))))

(defun resume-agent (ctx config id &key preset)
  "Resume one persisted agent under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE).

ID names the session log to open for write; it is the identity CREATE-AGENT
answers.  The persisted log is the source of the conversation, so a host that
keeps the id (an editor's chat record, a notebook cell) can reopen the same
conversation after disposing the tree and rebooting the image.

Resuming takes write ownership of the session first, which excludes a concurrent
resume of the same id in this process.  A missing log, an incompatible format, or
a session already owned signals; the caller decides whether to start a new
conversation.  The minimal tree mounts no persistence backend, so resume there
signals `unconfigured-persistence-error' rather than inventing a history.

PRESET, when stated, rejoins the live preset composition exactly as CREATE-AGENT
does; the persisted session's own event history is restored independently."
  (let* ((service (host:context-get ctx +agent-loop-service-name+))
         (normalized (normalize-agent-preset preset config))
         (presets (host:context-get
                   ctx eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+
                   :strict nil))
         (handle
           (eikonal.harness.native.agent:agent-factory-resume
            service ctx
            (list :resume-session-id id
                  :agent-options (getf normalized :options)
                  :setup (when presets
                           (lambda (agent-ctx agent)
                             (declare (ignore agent))
                             (eikonal.harness.native.agent-preset-registry:agent-preset-registry-mount
                              presets agent-ctx (getf preset :id))
                             ;; %SETUP-AND-PUBLISH calls a non-NIL setup return value as the
                             ;; commit thunk; MOUNT answers the preset id string, so swallow it.
                             nil))))))
    (values (getf handle :agent) id (getf handle :dispose))))

;;; ---------------------------------------------------------------------------
;;; One turn
;;; ---------------------------------------------------------------------------

(defun last-turn-checkpoint (session &optional events)
  "The data of the most recent `turn/checkpoint' row, or NIL.

This is a marker, not a rollback: the durable log is still append-only."
  (let ((events (or events
                    (eikonal.harness.native.session:session-events
                     session 0 nil :decode t))))
    (loop for index from (1- (length events)) downto 0
          for event = (aref events index)
          when (eq (eikonal.harness.native.session:event-type event)
                   :turn/checkpoint)
            return (eikonal.harness.native.session:event-data event))))

(defun last-turn-checkpoint-seq (session &optional events)
  "The event seq of the most recent `turn/checkpoint' row, or NIL."
  (let ((events (or events
                    (eikonal.harness.native.session:session-events
                     session 0 nil :decode t))))
    (loop for index from (1- (length events)) downto 0
          for event = (aref events index)
          when (eq (eikonal.harness.native.session:event-type event)
                   :turn/checkpoint)
            return (eikonal.harness.native.session:event-seq event))))

(defun rollback-to-checkpoint (store ctx session checkpoint-seq &optional child-id)
  "Fork SESSION at CHECKPOINT-SEQ (inclusive) and answer the child session.

This is the rollback primitive: the child contains the log up to and including
the pre-turn checkpoint and none of the turn's later events.  The source session
is untouched (the durable log stays append-only); a caller that wants the
editor's state rolled back switches to the child id.  A new child id is minted
when CHILD-ID is omitted."
  (eikonal.harness.native.session:session-store-fork
   store ctx session checkpoint-seq child-id))

(defun turn-metrics (session &optional events &key turn)
  "Read the last closed turn's observation: turn number, steps, wall time, reason.

TURN, when stated, restricts the answer to that turn number: a caller that just
started turn N wants N's metrics, not the last closed turn's (RF1.7 ③).

EVENTS may be passed when the caller already read them (RUN-TURN does).  Wall
time is the difference between the durable `turn/start' and `turn/end' event
times, in the same unit the session log uses; NIL time on either row answers
NIL.  A session whose last turn never closed has no `turn/end' and answers NIL."
  (let* ((events (or events
                     (eikonal.harness.native.session:session-events
                      session 0 nil :decode t)))
         (end (loop for index from (1- (length events)) downto 0
                    for event = (aref events index)
                    when (and (eq (eikonal.harness.native.session:event-type event)
                                  :turn/end)
                              (or (null turn)
                                  (eql turn (%turn-number-of event))))
                      return event)))
    (when end
      (let* ((data (eikonal.harness.native.session:event-data end))
             (turn (getf data :turn))
             (start (loop for index from (1- (length events)) downto 0
                          for event = (aref events index)
                          when (and (eq (eikonal.harness.native.session:event-type event)
                                        :turn/start)
                                    (eql turn
                                         (getf (eikonal.harness.native.session:event-data
                                                event)
                                               :turn)))
                            return event))
             (start-time (and start
                              (eikonal.harness.native.session:event-time start)))
             (end-time (eikonal.harness.native.session:event-time end))
             (steps (loop for event across events
                          count (and (eq (eikonal.harness.native.session:event-type event)
                                         :step/start)
                                     (eql turn
                                          (getf (eikonal.harness.native.session:event-data
                                                 event)
                                                :turn))))))
        (list :turn turn
              :steps steps
              :wall (and start-time end-time (- end-time start-time))
              :reason (getf data :reason))))))

(defun %check-turn-budget (name value)
  "Signal unless VALUE is NIL or a positive number.

RF1.7 ②: a zero budget is not a smaller turn, it is a turn that cannot open a
step.  `MAX-STEPS 0' used to leave the user message unclaimed in the inbox, so the
next RUN-TURN answered the old prompt instead of the new one.  The contract is now
explicit: budgets are positive; a caller that wants no work should not start a
turn."
  (when (and value (or (not (realp value)) (not (plusp value))))
    (error "~a must be a positive number or NIL; got ~s" name value)))

(defun %turn-number-of (event)
  "The turn number an event carries, or NIL for events outside a turn."
  (case (eikonal.harness.native.session:event-type event)
    ((:turn/start :turn/end)
     (getf (eikonal.harness.native.session:event-data event) :turn))
    (t nil)))

(defun %last-turn-number (events)
  "The highest turn number in EVENTS; 0 when there is none."
  (loop for event across events
        for number = (%turn-number-of event)
        when number maximize number into highest
        finally (return (or highest 0))))

(defun %turn-end-for (events turn)
  "The `turn/end' data whose :TURN is TURN, or NIL.

RUN-TURN's second value used to be the last `turn/end' in the whole session, so a
call that never opened its turn answered the previous turn's reason (RF1.7 ③).
Filtering by the turn this call was going to open makes the answer about this call
only: no turn means no reason."
  (loop for index from (1- (length events)) downto 0
        for event = (aref events index)
        when (and (eq (eikonal.harness.native.session:event-type event) :turn/end)
                  (eql turn (%turn-number-of event)))
          return (eikonal.harness.native.session:event-data event)))

(defun %open-turn-number (session)
  "The number of SESSION's currently open turn, or NIL."
  (let ((open nil))
    (loop for event across (eikonal.harness.native.session:session-events
                            session 0 nil :decode t)
          do (case (eikonal.harness.native.session:event-type event)
               (:turn/start (setf open (%turn-number-of event)))
               (:turn/end (setf open nil))))
    open))

(defun %record-recovery-decision (session kind decision &key turn attempt detail)
  "Append one `:turn/recovery' event, leaving the recovery itself untouched.

The decision is the durable audit record; a failed append must not replace the
failure whose recovery it was meant to describe, so it is contained here."
  (let ((arguments (list :kind kind :decision decision)))
    (when turn (setf arguments (append arguments (list :turn turn))))
    (when attempt (setf arguments (append arguments (list :attempt attempt))))
    (when detail (setf arguments (append arguments (list :detail detail))))
    (handler-case
        (eikonal.harness.native.session:session-append
         session
         (apply #'eikonal.harness.native.session:make-recovery-decision-event
                arguments))
      (error (condition)
        (declare (ignore condition))
        nil))))

(defun %provider-failure-detail (condition)
  "A short audit string for a PROVIDER-REQUEST-FAILED."
  (let* ((failure (eikonal.harness.native.llm:provider-request-failed-failure condition))
         (code (getf failure :code)))
    (format nil "provider=~a model=~a code=~a"
            (eikonal.harness.native.llm:provider-request-failed-provider condition)
            (eikonal.harness.native.llm:provider-request-failed-model condition)
            code)))

(defun %budget-detail (condition)
  "A short audit string for a TURN-BUDGET-EXHAUSTED."
  (let ((reason (eikonal.harness.native.agent-loop:turn-budget-exhausted-reason condition)))
    (format nil "budget=~a limit=~a"
            (getf reason :budget)
            (getf reason :limit))))

(defun call-with-turn-condition-recovery (agent policy function)
  "Install POLICY for model-request and budget failures around FUNCTION.

The restarts are established deeper than this HANDLER-BIND — inside the LLM
waterfall and the turn loop — so a policy decision must transfer control by
invoking one.  Every signalled condition is recorded as a `:turn/recovery'
event before the restart is invoked; declining (fail-fast) is recorded too.
Return FUNCTION's value unchanged when no handler chooses a restart."
  (let ((session (agent-session agent))
        (budget-attempt 0))
    (handler-bind
        ((eikonal.harness.native.llm:provider-request-failed
           (lambda (condition)
             (let ((attempt
                     (eikonal.harness.native.llm:provider-request-failed-attempt
                      condition)))
               (multiple-value-bind (action value)
                   (eikonal.harness.native.tools:decide-model-request-recovery
                    policy condition attempt)
                 (case action
                   (:retry
                    (%record-recovery-decision
                     session "model-request" "RETRY-MODEL-REQUEST"
                     :turn (%open-turn-number session)
                     :attempt attempt
                     :detail (%provider-failure-detail condition))
                    (invoke-restart
                     'eikonal.harness.native.llm:retry-model-request))
                   (:fallback
                    (%record-recovery-decision
                     session "model-request" "USE-FALLBACK-CHUNKS"
                     :turn (%open-turn-number session)
                     :attempt attempt
                     :detail (%provider-failure-detail condition))
                    (invoke-restart
                     'eikonal.harness.native.llm:use-fallback-chunks value))
                   (:debugger
                    (%record-recovery-decision
                     session "model-request" "DEBUGGER"
                     :turn (%open-turn-number session)
                     :attempt attempt
                     :detail (%provider-failure-detail condition))
                    (invoke-debugger condition))
                   (t
                    (%record-recovery-decision
                     session "model-request" "FAIL-FAST"
                     :turn (%open-turn-number session)
                     :attempt attempt
                     :detail (%provider-failure-detail condition))))))))
         (eikonal.harness.native.agent-loop:turn-budget-exhausted
           (lambda (condition)
             (let ((attempt budget-attempt))
               (incf budget-attempt)
               (multiple-value-bind (action limits)
                   (eikonal.harness.native.tools:decide-turn-budget-recovery
                    policy condition attempt)
                 (case action
                   (:continue
                    (%record-recovery-decision
                     session "turn-budget" "CONTINUE-TURN"
                     :turn (eikonal.harness.native.agent-loop:turn-budget-exhausted-turn
                            condition)
                     :attempt attempt
                     :detail (%budget-detail condition))
                    (apply #'invoke-restart
                           'eikonal.harness.native.agent-loop:continue-turn
                           limits))
                   (:debugger
                    (%record-recovery-decision
                     session "turn-budget" "DEBUGGER"
                     :turn (eikonal.harness.native.agent-loop:turn-budget-exhausted-turn
                            condition)
                     :attempt attempt
                     :detail (%budget-detail condition))
                    (invoke-debugger condition))
                   (t
                    (%record-recovery-decision
                     session "turn-budget" "FAIL-FAST"
                     :turn (eikonal.harness.native.agent-loop:turn-budget-exhausted-turn
                            condition)
                     :attempt attempt
                     :detail (%budget-detail condition)))))))))
      (funcall function))))

(defun %compose-turn-wrapper (agent recovery-policy turn-wrapper)
  "The wrapper the driver applies around one turn, or NIL.

RECOVERY-POLICY's tool and turn-condition recovery is the inner layer.
TURN-WRAPPER, when stated, runs outermost so a host can install its own
`handler-bind' on the thread that drives the turn (the agent thread once the
runner is in use) instead of relying on a binding around RUN-TURN, which does
not cross threads."
  (let ((recovery
          (and recovery-policy
               (lambda (thunk)
                 (eikonal.harness.native.tools:with-turn-recovery
                     (recovery-policy)
                   (call-with-turn-condition-recovery
                    agent recovery-policy
                    (lambda () (funcall thunk))))))))
    (cond
      ((and recovery turn-wrapper)
       (lambda (thunk)
         (funcall turn-wrapper (lambda () (funcall recovery thunk)))))
      (turn-wrapper
       (lambda (thunk) (funcall turn-wrapper thunk)))
      (t recovery))))

(defun %run-one-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                         max-cost prices checkpoint recovery-policy
                                         turn-wrapper)
  "Send PROMPT to AGENT as one user message, drive the turn, and answer its session.

MAX-STEPS / MAX-WALL-MS / MAX-TOKENS / MAX-COST, when non-NIL, bound the turn's
steps / wall clock / recorded prompt+completion tokens / priced usage;
reaching one appends `turn/end' with `:kind :budget' and the exhausted
budget (:budget :max-steps or :max-wall-ms) instead of opening another
step.  The wall budget is checked at step boundaries, not inside a
single request/tool.  NIL keeps the previous unbounded behavior.

A driver's wake-up is synchronous in this port, so the turn has run to its end by
the time this returns.

RECOVERY-POLICY, when stated, is an
`eikonal.harness.native.tools:recovery-policy'; the turn runs inside
`WITH-TURN-RECOVERY', so a failed tool call can be retried, continued or aborted
by the policy instead of only producing the canonical error result.  NIL keeps the
old behaviour (no handler installed).

Budgets must be positive when stated: a zero MAX-STEPS is refused instead of
starting a turn that can never open a step (RF1.7 ② — that turn used to leave the
user message unclaimed in the inbox).

The second value is **this turn's** `turn/end' data, or NIL when the turn never
closed one (a queued/rejected turn no longer answers the previous turn's reason).  A synchronous driver contains failures at its boundary, so the session
alone cannot tell a caller whether the turn completed, errored, or was aborted;
a host that wants to distinguish them reads this value instead of guessing from
the transcript."
  (%check-turn-budget "MAX-STEPS" max-steps)
  (%check-turn-budget "MAX-WALL-MS" max-wall-ms)
  (%check-turn-budget "MAX-TOKENS" max-tokens)
  (%check-turn-budget "MAX-COST" max-cost)
  (let ((eikonal.harness.native.agent-loop:*turn-max-steps* max-steps)
        (eikonal.harness.native.agent-loop:*turn-max-wall-ms* max-wall-ms)
        (eikonal.harness.native.agent-loop:*turn-max-tokens* max-tokens)
        (eikonal.harness.native.agent-loop:*turn-max-cost* max-cost)
        (eikonal.harness.native.agent-loop:*turn-prices* prices))
    (when checkpoint
      (eikonal.harness.native.session:session-append
       (agent-session agent) :turn/checkpoint
       (list :reason :pre-turn)))
    (let* ((session (agent-session agent))
           (events-before (eikonal.harness.native.session:session-events
                           session 0 nil :decode t))
           ;; The turn this call is about to open: numbers are 1-based and the
           ;; session keeps them across resumes, so one past the highest seen.
           (expected-turn (1+ (%last-turn-number events-before)))
           (message (create-user-message (vector (list :type :text :text prompt))
                                         (list :kind :user))))
      ;; RF1.7 ①: the budget belongs to this message.  A turn that starts now
      ;; still sees the caller's dynamic bindings, but a turn queued behind one
      ;; already running starts after they are gone; the driver reads these
      ;; options when the message becomes the waking message.
      (eikonal.harness.native.agent-loop:agent-register-turn-options
       agent message
       (list :max-steps max-steps
             :max-wall-ms max-wall-ms
             :max-tokens max-tokens
             :max-cost max-cost
             :prices prices
             ;; RF1.7 remainder: recovery-policy travels with the message as a
             ;; closure, not as the caller's dynamic binding.  A turn queued
             ;; behind a running one is driven by %KICK after this call's
             ;; implicit scope is gone; the closure still holds the policy
             ;; object and the driver invokes it around that turn.  Agent-loop
             ;; only calls the opaque wrapper, so it does not need to know the
             ;; tools package (which would close a dependency cycle).
             :turn-wrapper (%compose-turn-wrapper agent recovery-policy
                                                  turn-wrapper)))
      (unwind-protect
           (agent-followup agent message)
        ;; The driver clears the entry when it consumes the message; this covers
        ;; the paths that never started a turn (cancel, error before the wake).
        (eikonal.harness.native.agent-loop:agent-clear-turn-options agent message))
      (let ((events (eikonal.harness.native.session:session-events
                     session 0 nil :decode t)))
        (values session
                (%turn-end-for events expected-turn)
                (turn-metrics session events :turn expected-turn))))))

;;; ---------------------------------------------------------------------------
;;; Budget-exhausted turns can continue
;;; ---------------------------------------------------------------------------

(defparameter +budget-continue-prompt+
  "Continue from where the previous turn stopped; do not repeat progress already made."
  "The default user text used for an automatic budget-continuation turn.")

(defun %check-budget-continue-limit (value)
  "Signal unless VALUE is NIL or a non-negative integer."
  (unless (or (null value)
              (and (integerp value) (not (minusp value))))
    (error "BUDGET-CONTINUE-LIMIT must be a non-negative integer or NIL; got ~s"
           value)))

(defun budget-continue-p (rounds limit reason)
  "Whether another turn should follow a turn whose reason plist is REASON.

ROUNDS is the number of continuation turns already started, LIMIT the configured
maximum, and REASON the `:reason` member of this turn's `turn/end` data.  Only a
`:budget' finish can continue, and only while the limit has not been reached."
  (and limit
       (< rounds limit)
       (eq (getf reason :kind) :budget)
       t))

(defun %run-turn-inline (agent prompt &key max-steps max-wall-ms max-tokens
                                       max-cost prices checkpoint recovery-policy
                                       budget-continue-limit budget-continue-prompt
                                       turn-wrapper)
  "Send PROMPT to AGENT as one user message and drive its turn(s).

The budget keywords have the same meaning as before, and answer this call's
final `turn/end` reason together with its metrics.

BUDGET-CONTINUE-LIMIT, when a non-negative integer, permits up to that many
additional turns after a turn whose reason is `:budget'.  Each continuation is a
normal new turn with a user message built from BUDGET-CONTINUE-PROMPT (or
`+BUDGET-CONTINUE-PROMPT+' when that is NIL), so the model sees it and the
durable session records it.  A caller that wants automatic continuation owns the
decision to ask for it; the default (NIL or 0) preserves single-turn behaviour.

The second value is the final turn's `turn/end` data (the reason a host inspects
for completion), and the third value is that final turn's metrics."
  (%check-budget-continue-limit budget-continue-limit)
  (let ((rounds 0)
        (current prompt))
    (loop
      (multiple-value-bind (session reason metrics)
          (%run-one-turn agent current
                         :max-steps max-steps
                         :max-wall-ms max-wall-ms
                         :max-tokens max-tokens
                         :max-cost max-cost
                         :prices prices
                         :checkpoint checkpoint
                         :recovery-policy recovery-policy
                         :turn-wrapper turn-wrapper)
        (if (budget-continue-p rounds budget-continue-limit
                               (getf reason :reason))
            (progn
              (incf rounds)
              (setf current (or budget-continue-prompt
                                +budget-continue-prompt+)))
            (return (values session reason metrics)))))))

(defun run-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                    max-cost prices checkpoint recovery-policy
                                    budget-continue-limit budget-continue-prompt
                                    turn-wrapper)
  "Send PROMPT to AGENT as one user message and drive its turn(s).

The budget keywords have the same meaning as before, and answer this call's
final `turn/end' reason together with its metrics.

BUDGET-CONTINUE-LIMIT, when a non-negative integer, permits up to that many
additional turns after a turn whose reason is `:budget'.  Each continuation is a
normal new turn with a user message built from BUDGET-CONTINUE-PROMPT (or
`+BUDGET-CONTINUE-PROMPT+' when that is NIL), so the model sees it and the
durable session records it.  A caller that wants automatic continuation owns the
decision to ask for it; the default (NIL or 0) preserves single-turn behaviour.

RECOVERY-POLICY and TURN-WRAPPER travel with the message into the driver; see
%COMPOSE-TURN-WRAPPER.  TURN-WRAPPER is how a host installs its own
`handler-bind' on the thread that actually drives the turn: a binding around this
call does not cross threads once the agent's runner is in use.

HN1.5.3: AGENT's own thread runs the turn; a runner is started when the agent has
none.  This call waits for the answer unless it is already on that thread, so the
agent's session log and inbox have one writer.  A non-agent argument (the NIL a
caller uses to probe argument validation) still runs here and fails as before.

The second value is the final turn's `turn/end' data (the reason a host inspects
for completion), and the third value is that final turn's metrics."
  (%check-turn-budget "MAX-STEPS" max-steps)
  (%check-turn-budget "MAX-WALL-MS" max-wall-ms)
  (%check-turn-budget "MAX-TOKENS" max-tokens)
  (%check-turn-budget "MAX-COST" max-cost)
  (%check-budget-continue-limit budget-continue-limit)
  (let ((runner (and (typep agent 'agent)
                     (ensure-agent-runner agent))))
    (if (and runner
             (not (eq (eikonal.harness.util.threads:current-thread)
                      (agent-runner-thread runner))))
        (let ((ticket
                (agent-runner-call
                 runner
                 (lambda ()
                   (%run-turn-inline
                    agent prompt
                    :max-steps max-steps
                    :max-wall-ms max-wall-ms
                    :max-tokens max-tokens
                    :max-cost max-cost
                    :prices prices
                    :checkpoint checkpoint
                    :recovery-policy recovery-policy
                    :budget-continue-limit budget-continue-limit
                    :budget-continue-prompt budget-continue-prompt
                    :turn-wrapper turn-wrapper)))))
          (multiple-value-bind (settled values)
              (agent-ticket-wait ticket)
            (if settled
                (values-list values)
                (values nil nil nil))))
        (%run-turn-inline agent prompt
                          :max-steps max-steps
                          :max-wall-ms max-wall-ms
                          :max-tokens max-tokens
                          :max-cost max-cost
                          :prices prices
                          :checkpoint checkpoint
                          :recovery-policy recovery-policy
                          :budget-continue-limit budget-continue-limit
                          :budget-continue-prompt budget-continue-prompt
                          :turn-wrapper turn-wrapper))))

;;; ---------------------------------------------------------------------------
;;; A turn a host does not have to block on
;;; ---------------------------------------------------------------------------
;;; HN1.5: START-TURN submits the turn to the agent's own thread (the runner in
;;; native/agent-loop RUNNER.LISP) instead of spawning a fresh thread per call.
;;; That thread is the single writer for the session log and inbox, so a turn,
;;; a cancel, and a later submission are serialized by the mailbox rather than
;;; by the caller.  RUN-TURN remains the synchronous path.

(defstruct (turn-job (:constructor %make-turn-job (agent runner ticket thread)))
  "One RUN-TURN in flight on its agent's thread.

AGENT is the driver the turn belongs to, RUNNER its command mailbox, TICKET the
settlement of the submitted command, and THREAD the agent thread the turn runs
on.  The job is single-use."
  (agent nil :read-only t)
  (runner nil :read-only t)
  (ticket nil :read-only t)
  (thread nil :read-only t))

(defun start-turn (agent prompt &rest arguments)
  "Start `RUN-TURN' for AGENT and PROMPT on its agent thread; answer a TURN-JOB.

ARGUMENTS are RUN-TURN's keyword arguments.  The budgets are checked here, before
the command is submitted, so a caller's typo is a synchronous error instead of a
condition on the agent thread.  A failure inside the turn travels to TURN-JOB-WAIT.

The agent must be a live agent: START-TURN submits to the runner that owns the
agent's session log.  An agent without a runner gets one started, and that
runner lives until the agent's disposal."
  (loop for (key value) on arguments by #'cddr
        do (case key
             (:max-steps (%check-turn-budget "MAX-STEPS" value))
             (:max-wall-ms (%check-turn-budget "MAX-WALL-MS" value))
             (:max-tokens (%check-turn-budget "MAX-TOKENS" value))
             (:max-cost (%check-turn-budget "MAX-COST" value))
             (:budget-continue-limit (%check-budget-continue-limit value))
             (otherwise nil)))
  (let* ((runner (ensure-agent-runner agent))
         (ticket (agent-runner-call
                  runner
                  (lambda () (apply #'run-turn agent prompt arguments)))))
    (%make-turn-job agent runner ticket (agent-runner-thread runner))))

(defun turn-job-done-p (job)
  "Whether JOB's command has settled (the outcome is then readable)."
  (agent-ticket-done-p (turn-job-ticket job)))

(defun turn-job-wait (job &key timeout)
  "Wait for JOB and answer RUN-TURN's three values, re-signalling its failure.

With TIMEOUT (seconds), answer `(VALUES NIL :RUNNING NIL)` when JOB is still
running at the deadline; the job itself is left running and can be waited again
or cancelled."
  (multiple-value-bind (settled values)
      (agent-ticket-wait (turn-job-ticket job) :timeout timeout)
    (if settled
        (values-list values)
        (values nil :running nil))))

(defun turn-job-cancel (job &optional reason)
  "Cancel JOB's agent, defaulting the reason to a user cancellation.

The turn observes this at its next abort checkpoint; a tool body that never reads
the signal is bounded by its own timeout, exactly as a synchronous RUN-TURN is."
  (let ((agent (turn-job-agent job)))
    (when agent
      (agent-cancel agent (or reason (list :kind :user))))))

;;; ---------------------------------------------------------------------------
;;; Reading a turn back
;;; ---------------------------------------------------------------------------

(defun %message-text (message)
  "The concatenated text of MESSAGE's text content blocks."
  (with-output-to-string (out)
    (loop for block across (message-content message)
          when (eq (content-block-type block) :text)
            do (write-string (content-block-text block) out))))

(defun session-answer (session)
  "The final assistant message's text, read out of SESSION's derived history.

The last assistant message is the one the model finished on; an earlier one may
hold only a tool call, so its text is not the turn's answer."
  (let ((messages (session-derive-messages session))
        (found nil))
    (loop for index from (1- (length messages)) downto 0
          for message = (aref messages index)
          when (eq (message-role message) :assistant)
            do (setf found message)
               (return))
    (if found (%message-text found) "")))

(defun turn-transcript (session since &key since-seq)
  "The rows SESSION's history gained from message index SINCE, oldest first.

SINCE-SEQ, when true, reads SINCE as a durable event seq instead of a message
index.  That is the stable cursor: a surface replacement (compaction) rebuilds
the derived history and shifts every message index after the replaced span,
while a newly appended message keeps the seq it was logged with.  A host that
holds the event count from before the turn must use this form, or a compaction
in the middle of the turn makes it project the wrong rows.

A row is a plist whose `:KIND' is `:reasoning', `:text', `:tool-call' (`:NAME' and
`:ARGUMENTS'), or `:tool-result' (`:TEXT' and `:IS-ERROR'), so a surface renders
one turn's work without knowing which tools the tree mounted.  A user message's
own text is left out: the caller typed it and already has it.

A tool result is a native V4 `:TOOL'-role message, so its row is made from the
message itself: `:TEXT' is the message's own text blocks (there is no wrapping
`tool-result' block to descend into) and `:IS-ERROR' is the message's failure
member.  The V3 shape — a user message holding a `tool-result' block — never
reaches this reader, because the derived history states the current format.

A `:text' row also carries `:FINAL': true when its assistant message has no
tool-call block, meaning it is the step's own answer rather than narration
between tool calls.  A surface that only blows up the final answers (eikonal's
chat panel) reads it to fold everything between them."
  (let* ((entries (eikonal.harness.native.session:session-derive-message-entries session))
         (messages (if since-seq
                       (loop for (seq . message) in entries
                             when (>= seq since)
                               collect message)
                       (mapcar #'cdr (nthcdr (min since (length entries)) entries))))
         (rows '()))
    (flet ((row (&rest fields) (push fields rows)))
      (dolist (message messages)
        (let ((has-tool-calls
                (loop for block across (message-content message)
                      thereis (eq (content-block-type block) :tool-call))))
          (if (eq (message-role message) :tool)
              (row :kind :tool-result
                   :text (%message-text message)
                   :is-error (not (null (message-is-error message))))
              (loop for block across (message-content message)
                    do (case (content-block-type block)
                         (:reasoning
                          (row :kind :reasoning
                               :text (content-block-text block)))
                         (:text
                          (when (eq (message-role message) :assistant)
                            (row :kind :text
                                 :final (not has-tool-calls)
                                 :text (content-block-text block))))
                         (:tool-call
                          (row :kind :tool-call
                               :name (content-block-name block)
                               :arguments (content-block-arguments block)))))))))
    (nreverse rows)))
