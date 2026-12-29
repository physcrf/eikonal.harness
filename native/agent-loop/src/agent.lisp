;;;; agent.lisp --- the default driver over queued turns and step-boundary input
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/agent.ts).
;;;;
;;;; Every request is derived from the session log.  The driver owns one session's
;;;; turns and steps: it claims queued input at each boundary, assembles the prompt
;;;; and the runtime context, proposes a call configuration, logs the envelope, and
;;;; folds the model's stream into durable messages and scheduled tool calls.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The phase is a class, and a signal stands in for the controller
;;;;     `Phase' is a discriminated union; this port keeps it as an AGENT-PHASE
;;;;     object whose `KIND' is `:IDLE', `:MAINTENANCE', or `:RUNNING'.  The
;;;;     original carries an `AbortController' per active phase; its only two uses
;;;;     are reading `.signal' and calling `.abort(cause)', which is exactly
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT's abort signal, so the signal itself is stored.
;;;;     A running phase's TURN, STEP, SIGNAL, and WAKE-REQUESTED are accessor
;;;;     places, which is what the original's `phase.wakeRequested = …' and
;;;;     `phase.step = …' mutate.
;;;;
;;;;   `activityDone' has no counterpart
;;;;     Upstream resolves a void promise when a driver or maintenance task
;;;;     converges, and `whenIdle' spins until the observed promise stops being
;;;;     replaced.  A synchronous port has no work outliving its call, so
;;;;     `AGENT-WHEN-IDLE' answers whether no active driver or maintenance task
;;;;     remains — the reading that generic's own docstring states.
;;;;
;;;;   The constructor is a function, in two phases
;;;;     The scope is keyed by the agent and the client context is the scope's, so
;;;;     the dispatcher and the inbox can only be built after the instance exists.
;;;;     `MAKE-REACT-LOOP-AGENT' therefore allocates, then installs them, which is
;;;;     what the original's constructor body does; a Common Lisp class has no
;;;;     way to reference `this' before it is allocated.
;;;;
;;;;   `agent-ctx' and `agent-inbox' are specialized readers
;;;;     The base class stores both in slots, and the loop's inbox is a live
;;;;     projection facade over the agent-scoped context.  Answering them from
;;;;     the driver's own slots is the shape REACT-LOOP-INBOX already uses for the
;;;;     base inbox's two lists, and it keeps the base class's own slots unused
;;;;     rather than reaching into another package's slot names.
;;;;
;;;;   `AGGREGATE-ERROR' is a named error
;;;;     The original throws an `AggregateError' carrying the stream failure and
;;;;     the rejected settlement as `errors'.  A Common Lisp condition carries one
;;;;     report, so the port signals `STREAM-SETTLEMENT-ERROR', which names both
;;;;     in its report and keeps each as its own reader.
;;;;
;;;;   `structuredClone', `deepFreeze', and `WeakSet' are not ported
;;;;     `DEEP-FREEZE' is the identity function here and `OBJECT.FREEZE' has no
;;;;     counterpart, so the frozen-message bookkeeping goes with them.  The one
;;;;     clone that is load-bearing is `REQUEST-PROPOSAL': it must hand out a
;;;;     configuration detached from the logged header, which `%REQUEST-PROPOSAL'
;;;;     builds a fresh.
;;;;
;;;;   The header reason marker is a keyword
;;;;     `reason' is a string on the wire, and this port spells that vocabulary as
;;;;     keywords, which is the spelling EIKONAL.HARNESS.CORE.SESSION's envelope validates and
;;;;     its own readers compare against.  A string would be refused the moment a
;;;;     log this driver wrote was replayed through `SESSION-CREATE'.
;;;;
;;;;   `Infinity' is `MOST-POSITIVE-FIXNUM'
;;;;     A splice at an unbounded position is an append, and that is the splice
;;;;     implementation's own reading of an index past the end.
;;;;
;;;;   `AbortSignal.throwIfAborted' is `%THROW-IF-ABORTED'
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT's signal carries the abort state and the reason but no
;;;;     throwing reader, so this file writes the one call the driver needs.

(in-package #:eikonal.harness.native.agent-loop)

;;; The turn-budget specials are DEFINED near the turn runner below, but they are
;;; first BOUND at the option-registration path above it.  Declaring them special
;;; here makes those earlier LETs dynamic; without it SBCL compiles them as
;;; lexical bindings (and warns), so a caller's budget would never reach the
;;; driver.  The DEFVARs stay where the documentation for each budget lives.
(declaim (special *turn-max-steps* *turn-max-wall-ms* *turn-max-tokens*
                  *turn-max-cost* *turn-prices*))

(defvar *reported-failure* nil
  "The condition %THROW-ERROR published in the current %KICK, or NIL.

Bound by %KICK so its containment handler can tell a failure the driver already
reported through `agent/error' from one that escaped the turn cleanup without a
report.  A non-condition thrown value is normalized here, which is the value the
notification carries.")

;;; ---------------------------------------------------------------------------
;;; Small readers
;;; ---------------------------------------------------------------------------

(defun %cause-kind (cause)
  "The kind CAUSE names, or CAUSE itself when it is not a record.

`AgentCancelCause' is a closed union whose tag is `kind'; this port spells that
tag as a keyword, so a cancellation may arrive either as the keyword itself or as
the `(:KIND …)' record.  Reading both here is what keeps the disposal test total."
  (if (consp cause) (getf cause :kind) cause))

(defun %turn-error (condition)
  "Project CONDITION into the `:error' member of `turn/end'.

An LLM-ERROR answers its own failure record, which carries provider facts the
generic shape cannot.  Every other HARNESS.ERROR keeps its stable code: the
durable turn/end row is what a later reader routes on, and flattening a
dispatch timeout, an activation refusal, or an FS failure to UNKNOWN would
erase the only programmatic fact there.  A foreign condition has no code, so it
renders through ERROR-CHAIN under UNKNOWN."
  (cond ((typep condition 'llm-error)
         (llm-error-failure condition))
        ((typep condition 'harness.error)
         (list :message (error-chain condition)
               :code (harness.error.code condition)))
        (t (list :message (error-chain condition)
                 :code "UNKNOWN"))))

(defun %throw-if-aborted (signal)
  "Re-signal SIGNAL's abort reason when it has aborted."
  (when (abort-signal-aborted-p signal)
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason)))))

(defun %request-proposal (header)
  "HEADER's configuration with adapter-derived values removed.

Plugins proposing the next request config must not be handed a value the adapter
supplied, or the adapter's own default would be restated as a caller choice and
never re-resolved.  An absent adapter-default record means nothing was derived,
and the logged configuration is handed over as it stands."
  (let ((defaults (getf header :adapter-defaults))
        (config (getf header :config)))
    (if (null defaults)
        config
        (let ((proposal '()))
          ;; PREPENDED and reversed at the end, so the spine is consed once per
          ;; kept field rather than copied once per kept field.
          (loop for (key value) on config by #'cddr
                unless (or (and (eq key :reasoning-effort)
                                (eq (getf defaults :reasoning-effort) t))
                           (and (eq key :max-tokens)
                                (eq (getf defaults :max-tokens) t)))
                  do (setf proposal (revappend (list key value) proposal)))
          (nreverse proposal)))))

;;; ---------------------------------------------------------------------------
;;; The driver
;;; ---------------------------------------------------------------------------

(defclass agent-phase ()
  ((kind :initarg :kind :reader phase-kind)
   (signal :initarg :signal :initform nil :accessor phase-signal)
   (turn :initarg :turn :initform nil :accessor phase-turn)
   (step :initarg :step :initform nil :accessor phase-step)
   (last-turn :initarg :last-turn :initform nil :accessor phase-last-turn)
   (wake-requested :initarg :wake-requested :initform nil
                   :accessor phase-wake-requested))
  (:documentation
   "One driver's lifecycle phase: idle, maintenance, or running.

KIND is immutable, which is what keeps the phase's own transitions explicit: a
different kind is a different phase object, committed through SET-PHASE.  TURN,
STEP, SIGNAL, and WAKE-REQUESTED are the running phase's mutable state, which the
original mutates in place on its Phase object."))

(defclass turn ()
  ((number :initarg :number :reader turn-number)
   (reason :initarg :reason :initform nil :accessor turn-reason))
  (:documentation
   "One turn: its 1-based number and, once it ends, its reason plist."))

(defclass agent-step ()
  ((turn :initarg :turn :reader step-turn)
   (number :initarg :number :reader step-number)
   (reason :initarg :reason :initform nil :accessor step-reason))
  (:documentation
   "One step inside TURN: its 1-based number and, once it ends, its end reason."))

(defun make-turn (&rest initargs)
  "Build one TURN from INITARGS."
  (apply #'make-instance 'turn initargs))

(defun make-step (&rest initargs)
  "Build one STEP from INITARGS."
  (apply #'make-instance 'agent-step initargs))

(defmethod print-object ((turn turn) stream)
  "Print TURN as its number."
  (print-unreadable-object (turn stream :type t)
    (format stream "~a" (turn-number turn))))

(defmethod print-object ((step agent-step) stream)
  "Print STEP as its turn and step number."
  (print-unreadable-object (step stream :type t)
    (format stream "~a.~a" (turn-number (step-turn step)) (step-number step))))

(defun phase-turn-number (phase)
  "The number of PHASE's current turn, or 0 when none was opened."
  (let ((turn (phase-turn phase)))
    (if turn (turn-number turn) 0)))

(defun phase-step-number (phase)
  "The number of PHASE's current step, or 0 when none was opened."
  (let ((step (phase-step phase)))
    (if step (step-number step) 0)))

(defun make-agent-phase (&rest initargs)
  "Build one AGENT-PHASE from INITARGS.

A function rather than a DEFSTRUCT-style constructor because the phase is a class:
the class exists for the accessors and the two inspection methods, not for a
structural type."
  (apply #'make-instance 'agent-phase initargs))

(defmethod print-object ((phase agent-phase) stream)
  "Print PHASE as its kind and the turn/step position it holds."
  (print-unreadable-object (phase stream :type t)
    (format stream "~(~a~)~@[ turn=~a~]~@[ step=~a~]"
            (phase-kind phase) (phase-turn-number phase) (phase-step-number phase))))

(defmethod describe-object ((phase agent-phase) stream)
  "Describe PHASE's kind and the fields a running phase carries."
  (format stream "~&~a~%  kind: ~(~a~)~%  turn: ~a~%  step: ~a~%  last turn: ~a~%  wake: ~a~%"
          phase (phase-kind phase) (phase-turn-number phase) (phase-step-number phase)
          (phase-last-turn phase) (phase-wake-requested phase)))

(defclass react-loop-agent (agent)
  ((loop-ctx :initarg :loop-ctx :reader %agent-loop-ctx)
   (phase :initarg :phase :accessor %agent-phase)
   (request-surface-generation :initarg :request-surface-generation
                               :accessor %agent-surface-generation)
   (dispatch :initarg :dispatch :accessor %agent-dispatch)
   (scope :initarg :scope :accessor %agent-scope)
   (dispatch-pool :initarg :dispatch-pool :initform nil :reader %agent-dispatch-pool)
   ;; The four services a driver reaches through its loop.  They are constructor
   ;; arguments of the loop service, carried here so a driver body resolves no
   ;; service through a context lookup.
   (agents :initarg :agents :initform nil :reader %agent-registry)
   (tool-runtime :initarg :tool-runtime :initform nil :reader %agent-tool-runtime)
   (prompt-registry :initarg :prompt-registry :initform nil :reader %agent-prompt-registry)
   (agent-context :initarg :agent-context :initform nil :accessor %agent-context)
   (agent-inbox :initarg :agent-inbox :initform nil :accessor %agent-inbox)
   (runtime-context :initarg :runtime-context :initform nil
                    :accessor %agent-runtime-context)
   (system-prompt :initarg :system-prompt :initform nil
                  :accessor %agent-system-prompt)
   ;; Whether this loop instance has appended its initial/resume request anchor.
   (request-header-logged :initform nil :accessor %agent-request-header-logged)
   ;; The last prompt/tool/model version labels this loop logged, so an unchanged
   ;; request does not repeat the event.
   (request-versions :initform nil :accessor %agent-request-versions)
   ;; A teardown that lands during an active turn cannot close the session yet:
   ;; the turn's closing events are still to come.  It parks here and runs when
   ;; the phase returns to idle.
   (pending-teardown :initform nil :accessor %agent-pending-teardown)
   ;; Surface generation at attachment or the preceding built request.
   (step-tool-set :initform nil :accessor %agent-step-tool-set)
   (assistant-stream-revision :initform 0 :accessor %agent-stream-revision)
   (assistant-attempt-counter :initform 0 :accessor %agent-attempt-counter)
   ;; RF1.7 ①: the budget of a queued turn belongs to its message, not to the
   ;; caller's dynamic extent.  RUN-TURN registers options keyed by the message it
   ;; queued; the driver binds them around the turn that claims that message.
   (turn-options :initform (make-hash-table :test #'equal)
                 :reader %agent-turn-options))
  (:documentation
   "The default Agent: one session driven through turn and step boundaries.

The agent-scoped context, its dispatcher, its inbox, and the two loop-owned
projections are installed by MAKE-REACT-LOOP-AGENT once the instance exists,
because the scope is keyed by the agent itself."))

(defmethod agent-ctx ((agent react-loop-agent))
  "The agent-scoped context, whose contributions unwind with its disposal."
  (%agent-context agent))

(defmethod agent-inbox ((agent react-loop-agent))
  "The live durable inbox over this agent's session log."
  (%agent-inbox agent))

(defmethod agent-status ((agent react-loop-agent))
  "The lifecycle state mirrored on every `agent/status' transition.

A maintenance task owns the agent without driving a turn, and public status stays
`idle' throughout, which is why the two are reported alike."
  (if (member (phase-kind (%agent-phase agent)) '(:idle :maintenance))
      :idle
      :running))

(defun make-react-loop-agent (loop-ctx id options session
                              &key pool agents projections tool-runtime system-prompt)
  "One driver over SESSION, owned by LOOP-CTX, named ID, routed by OPTIONS.

POOL is the worker pool each parallel-safe tool group dispatches through; NIL
means every call runs on the caller's own thread, which is what a driver built
outside the factory gets.  AGENTS, PROJECTIONS, TOOL-RUNTIME, and SYSTEM-PROMPT are
the four services the driver reaches; the loop service passes them from its own
constructor arguments, and a caller that built a driver outside the factory must
state them (a missing one is a driver that cannot reach its registry, not a
tree lookup).

The last turn is read from the session's own turn-boundary unit through the
AgentRegistry that owns it, so a resumed session continues its numbering; a
composition without that service reads no boundary, which is the zero a fresh
session starts from."
  (let* (;; The registry owns the unit; a driver built outside a composition that
         ;; mounts `agents' reads no boundary, which is the zero a fresh session
         ;; starts from.
         (boundary (and agents (agent-registry-turn-boundary-of agents session)))
         (agent (make-instance 'react-loop-agent
                               :id id
                               :options options
                               :session session
                               :loop-ctx loop-ctx
                               :dispatch-pool pool
                               :agents agents
                               :tool-runtime tool-runtime
                               :prompt-registry system-prompt
                               :phase (make-agent-phase :kind :idle
                                            :last-turn (or (getf boundary :last-turn) 0))
                               :request-surface-generation
                               (surface-manager-content-generation (session-surface session)))))
    (let* ((dispatch (agent-events loop-ctx agent))
           (scope (create-scope loop-ctx agent :auto-isolate t))
           (ctx (scope-ctx scope)))
      (setf (%agent-dispatch agent) dispatch
            (%agent-scope agent) scope
            (%agent-context agent) ctx
            (%agent-inbox agent)
            (make-react-loop-inbox projections session dispatch))
      (setf (%agent-runtime-context agent) (make-runtime-context-projection ctx session)
            (%agent-system-prompt agent) (make-system-prompt-projection session)))
    agent))

(defun %set-phase (agent next)
  "Commit NEXT as AGENT's phase and publish the status transition it caused.

Returning to `:idle' also runs a teardown that was deferred while the turn was
still unwinding, so the session's closing events precede its removal."
  (let ((previous (agent-status agent)))
    (setf (%agent-phase agent) next)
    (let ((status (agent-status agent)))
      (unless (eq status previous)
        (agent-dispatch-emit (%agent-dispatch agent) :agent/status (list :status status))))
    (when (and (eq (phase-kind next) :idle)
               (%agent-pending-teardown agent))
      (let ((teardown (%agent-pending-teardown agent)))
        (setf (%agent-pending-teardown agent) nil)
        (handler-case (funcall teardown)
          (error (condition)
            ;; The caller that began the disposal has already returned; a
            ;; deferred durability failure has nowhere to propagate, so it is
            ;; logged rather than lost.
            (let ((ctx (%agent-context agent)))
              (when ctx
                (host:logger-warn (host:context-logger ctx) "~a"
                                    (format nil "agent ~s deferred teardown failed: ~a"
                                            (agent-id agent) (princ-to-string condition))))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Submitting input
;;; ---------------------------------------------------------------------------

(defun %agent-send-direct (agent message target wakeup)
  "Route MESSAGE to an inbox boundary and optionally wake the driver.

Waking input cannot join an aborted activity, so it starts the next turn.  The
classification is captured before the insertion, so a reentrant cancel from a
splice observer cannot reclassify it.  RUNNER.LISP defines the method that
submits a call from another thread to the agent's mailbox."
  (let* ((phase (%agent-phase agent))
         (waking-after-abort (and wakeup
                                  (not (eq (phase-kind phase) :idle))
                                  (abort-signal-aborted-p (phase-signal phase)))))
    (inbox-splice (agent-inbox agent)
                  (if waking-after-abort :next-turn target)
                  most-positive-fixnum 0 (vector message))
    (when wakeup (%wake-driver agent waking-after-abort)))
  nil)

(defun %turn-option-key (message)
  "The key a message's turn options live under: its identity id when it has one.

The inbox durably encodes a message through JSON before it becomes the head of a
turn, so the object registered by RUN-TURN and the head read by the driver are
not EQ.  The message id survives that round-trip, so options key by id (falling
back to the object for a message without one)."
  (or (ignore-errors (message-id message)) message))

(defun agent-register-turn-options (agent message options)
  "Attach OPTIONS to the turn MESSAGE will open, and answer OPTIONS.

A queued turn starts after the caller's dynamic bindings are gone (RF1.7 ①), so
the budget and the recovery wrapper have to travel with the message.  The driver
reads and clears the entry when that message becomes the turn's waking message.
A NIL OPTIONS or MESSAGE is a no-op, so callers that do not budget pay nothing."
  (when (and agent message options)
    (setf (gethash (%turn-option-key message) (%agent-turn-options agent)) options))
  options)

(defun agent-turn-options (agent message)
  "The options registered for MESSAGE, or NIL."
  (and agent message (%agent-turn-options agent)
       (gethash (%turn-option-key message) (%agent-turn-options agent))))

(defun agent-clear-turn-options (agent message)
  "Drop MESSAGE's registered options; safe when there are none."
  (when (and agent message)
    (remhash (%turn-option-key message) (%agent-turn-options agent)))
  nil)

(defun %next-turn-head (agent)
  "The message the next turn will wake for, or NIL."
  (let* ((inbox (agent-inbox agent))
         (pending (and inbox (inbox-next-turn inbox))))
    (and pending (plusp (length pending)) (aref pending 0))))

(defmethod agent-followup ((agent react-loop-agent) message)
  "Queue an ordinary follow-up turn and wake the driver."
  (agent-send agent message :next-turn t))

(defmethod agent-steer ((agent react-loop-agent) message)
  "Submit steering for the nearest step."
  (agent-send agent message :next-step t))

(defmethod agent-inject ((agent react-loop-agent) message)
  "Queue model-facing context for the next pre-step without waking the driver."
  (agent-send agent message :next-step nil))

(defun %cancel-keeps-inbox-p (options)
  "Whether agent-cancel's OPTIONS keep the durable inbox instead of clearing it."
  (getf options :keep-inbox))

(defun %agent-cancel-direct (agent cause &optional options)
  "Clear queued work and abort the active activity on this thread.

The inline half of AGENT-CANCEL.  RUNNER.LISP defines the method that routes a
call from another thread through the mailbox; this is what the runner thread
itself runs."
  (unless (%cancel-keeps-inbox-p options)
    (inbox-clear (agent-inbox agent))
    (let ((phase (%agent-phase agent)))
      (unless (eq (phase-kind phase) :idle)
        (setf (phase-wake-requested phase) nil))))
  (let ((phase (%agent-phase agent)))
    (unless (eq (phase-kind phase) :idle)
      (abort-signal-abort (phase-signal phase) cause)))
  nil)

(defun %agent-run-maintenance-direct (agent task)
  "Run one non-turn maintenance TASK from the true idle phase on this thread."
  (unless (eq (phase-kind (%agent-phase agent)) :idle)
    (error 'agent-busy-error :id (agent-id agent)))
  (let* ((signal (make-abort-signal))
         (maintenance (make-agent-phase :kind :maintenance
                            :signal signal
                            :last-turn (phase-last-turn (%agent-phase agent))
                            :wake-requested nil)))
    (%set-phase agent maintenance)
    (unwind-protect
         (funcall task signal)
      (%set-phase agent (make-agent-phase :kind :idle :last-turn (phase-last-turn maintenance)))
      (unless (eq (%cause-kind (abort-signal-reason signal)) :disposed)
        ;; HN1.5.5: commands queued while maintenance held the agent are applied
        ;; before the maintenance call returns.  One at a time, so a waking input
        ;; opens its turn and that turn's own pump still sees the commands
        ;; behind it — the synchronous driver's quiescence on return.
        (agent-pump-commands agent)
        (when (and (phase-wake-requested maintenance)
                   (eq (phase-kind (%agent-phase agent)) :idle)
                   (inbox-has-pending-p (agent-inbox agent)))
          (%wake-driver agent))))))

;;; ---------------------------------------------------------------------------
;;; The driver boundary
;;; ---------------------------------------------------------------------------

(defun %wake-driver (agent &optional wake-after-abort)
  "Start one driver, or latch its wake behind maintenance or an aborted activity.

A wake sent while idle always opens its turn boundary, even when its message was
cleared; only a latched replay is suppressed when the queue no longer holds the
wake.  WAKE-AFTER-ABORT is the classification AGENT-SEND captured before the
inbox insertion."
  (let ((phase (%agent-phase agent)))
    (if (eq (phase-kind phase) :idle)
        ;; Maintenance and aborted drivers cannot deliver the wake: latch it for
        ;; replay at convergence.  Live drivers claim queued work themselves, and
        ;; disposal never latches, so teardown waits on no model turn.
        (let ((agents (%agent-registry agent)))
          (%set-phase agent (make-agent-phase :kind :running
                                  :signal (make-abort-signal)
                                  :turn (make-turn :number (phase-last-turn phase))
                                  :step nil
                                  :wake-requested nil))
          (agent-registry-with-initiator agents agent (lambda () (%kick agent))))
        (let ((reason (abort-signal-reason (phase-signal phase))))
          (when (and (not (eq (%cause-kind reason) :disposed))
                     (or (eq (phase-kind phase) :maintenance) wake-after-abort))
            (setf (phase-wake-requested phase) t))
          nil))))

(defun %throw-error (agent error)
  "Report one failure at its live boundary, then preserve it for driver containment.

The condition that is published is also bound in *REPORTED-FAILURE*, so %KICK's
containment handler does not report the same failure twice."
  (let* ((phase (%agent-phase agent))
         (running (eq (phase-kind phase) :running))
         (condition (if (typep error 'condition)
                        error
                        (make-condition 'simple-error
                                        :format-control "~a"
                                        :format-arguments (list error)))))
    (setf *reported-failure* condition)
    (agent-dispatch-emit (%agent-dispatch agent) :agent/error
                         (list :turn (if running (phase-turn-number phase) (phase-last-turn phase))
                               :step (if running (phase-step-number phase) 0)
                               :error condition))
    (error condition)))

(defun %contain-unreported-failure (agent condition &key (boundary :driver))
  "Record a failure that escaped a turn boundary without a report.

The `agent/error' event is the durable observation; AGENT-FAILURE-CONTAINED is the
typed live notification.  BOUNDARY names where the failure was contained.  The
containment itself stays the outcome — an unhandled SIGNAL returns — so a shipped
driver still converges instead of replacing one failure with another."
  (let* ((phase (%agent-phase agent))
         (running (eq (phase-kind phase) :running))
         (turn (if running (phase-turn-number phase) (phase-last-turn phase)))
         (step (if running (phase-step-number phase) 0)))
    (unless (eq *reported-failure* condition)
      (agent-dispatch-emit (%agent-dispatch agent) :agent/error
                           (list :turn turn :step step :error condition)))
    (signal 'agent-failure-contained
            :turn turn
            :step step
            :boundary boundary
            :failure condition)))

(defun %kick (agent)
  "Drive AGENT's queued turns until none is left, containing every failure.

A failure %THROW-ERROR already reported is contained without a second record; one
that escaped the turn's own cleanup (a rejected `step/end' append, a turn
boundary entered before its handler ran) is recorded through
%CONTAIN-UNREPORTED-FAILURE instead of becoming NIL silently.  Cancellation is
contained without an error record, as before."
  (let ((*reported-failure* nil))
    (unwind-protect
         (handler-case
             (loop
               (let* ((head (%next-turn-head agent))
                      (options (and head (agent-turn-options agent head))))
                 (let ((*turn-max-steps*
                         (or (getf options :max-steps) *turn-max-steps*))
                       (*turn-max-wall-ms*
                         (or (getf options :max-wall-ms) *turn-max-wall-ms*))
                       (*turn-max-tokens*
                         (or (getf options :max-tokens) *turn-max-tokens*))
                       (*turn-max-cost*
                         (or (getf options :max-cost) *turn-max-cost*))
                       (*turn-prices*
                         (or (getf options :prices) *turn-prices*))
                       (wrapper (getf options :turn-wrapper)))
                   (let ((more (if wrapper
                                   (funcall wrapper (lambda () (%turn agent)))
                                   (%turn agent))))
                     (when head (agent-clear-turn-options agent head))
                     (unless more (return))))))
           (error (condition)
             (unless (or (eq *reported-failure* condition)
                         (abort-signal-aborted-p (phase-signal (%agent-phase agent))))
               (%contain-unreported-failure agent condition))
             nil))
    (let ((phase (%agent-phase agent)))
      (%clear-step-tool-set agent)
      (when (eq (phase-kind phase) :running)
        (let ((turn (phase-turn phase))
              (wake (phase-wake-requested phase)))
          (%set-phase agent (make-agent-phase :kind :idle
                                             :last-turn (phase-turn-number phase)))
          (when (and wake (inbox-has-pending-p (agent-inbox agent)))
            (%wake-driver agent))))))
    nil))

;;; ---------------------------------------------------------------------------
;;; One proposed step
;;; ---------------------------------------------------------------------------

(defun %install-step-tool-set (agent set)
  "Adopt SET as the admission the step about to run uses.

The previous step's set is closed first: its batch has settled, and a late
condition result must not revive a registration the step already approved."
  (let ((previous (%agent-step-tool-set agent)))
    (when previous
      (resolved-tool-set-dispose previous)))
  (setf (%agent-step-tool-set agent) set))

(defun %clear-step-tool-set (agent)
  "Close whatever admission the last step installed."
  (let ((set (%agent-step-tool-set agent)))
    (when set
      (resolved-tool-set-dispose set)
      (setf (%agent-step-tool-set agent) nil))))

(defun %pre-step (agent target turn step)
  "Claim one step's input and assemble the prompt and context it enters with."
  (unless (eq (phase-kind (%agent-phase agent)) :running)
    (error 'agent-phase-error :id (agent-id agent) :site "pre-step"))
  (let* ((signal (phase-signal (%agent-phase agent)))
         (options (agent-options agent))
         (selection (list :provider (agent-options-provider options)
                          :model (agent-options-model options)))
         ;; Resolved before the prompt is assembled: the declarations a step sees
         ;; are the ones its admission admits, which is what makes a conditional
         ;; tool absent from the request rather than merely refused at dispatch.
         (tool-set (tool-runtime-resolve
                    (%agent-tool-runtime agent)
                    (list :agent agent :model-selection selection :signal signal)))
         (claimed (progn (%install-step-tool-set agent tool-set)
                         (inbox-claim (agent-inbox agent) target turn)))
         (assembly (system-prompt-assemble
                    (%agent-prompt-registry agent)
                    (%agent-loop-ctx agent)
                    (assemble-context-for agent signal turn step
                                          :tool-set tool-set
                                          :model-selection selection))))
    (%throw-if-aborted signal)
    (let* ((sections (render-context-sections assembly))
           (context (runtime-context-projection-project
                     (%agent-runtime-context agent)
                     (join-context-sections sections)
                     sections))
           (decision (agent-dispatch-waterfall
                      (%agent-dispatch agent) :agent/pre-step
                      (list :messages claimed :turn turn :step step :signal signal)
                      (lambda ()
                        (list :kind :enter
                              :messages (if (null context)
                                            claimed
                                            (concatenate 'vector claimed
                                                         (vector context))))))))
      (%throw-if-aborted signal)
      (if (eq (getf decision :kind) :reject)
          decision
          (append decision (list :assembly assembly))))))

(defun %tools-changed (agent tools)
  "Whether the assembled TOOLS differ from the logged request header's."
  (let ((baseline (session-request-header (agent-session agent))))
    (if (null baseline)
        nil
        (not (header-equals
              baseline
              (canonical-header (list :config (getf baseline :config)
                                      :adapter-defaults (getf baseline :adapter-defaults)
                                      :tools tools)))))))

;;; ---------------------------------------------------------------------------
;;; One turn
;;; ---------------------------------------------------------------------------

(defvar *turn-max-steps* nil
  "Bound by the embedding caller: max steps in one turn, or NIL for no limit.

  A turn that reaches the limit still appends `turn/end' with
  `:kind :budget :budget :max-steps :limit N' — the durable reason a reader
  routes on — instead of taking another model step.")

(defvar *turn-max-wall-ms* nil
  "Bound by the embedding caller: max wall-clock milliseconds in one turn.

  Checked at step boundaries (before opening a step and after one settles); a
  single in-flight request/tool is not interrupted by this budget yet.  Reaching
  it appends `turn/end' with `:kind :budget :budget :max-wall-ms'.")

(defvar *turn-max-tokens* nil
  "Bound by the embedding caller: max prompt+completion tokens in one turn.

  Sums the turn's recorded :assistant/message :usage rows at step boundaries;
  reaching it appends `turn/end' with `:kind :budget :budget :max-tokens'.")

(defun %turn-used-tokens (session turn)
  "Sum the turn's recorded usage (input/output/cache read+write)."
  (loop for event across (eikonal.harness.native.session:session-events
                          session 0 nil :decode t)
        for data = (eikonal.harness.native.session:event-data event)
        when (and (eq (eikonal.harness.native.session:event-type event)
                      :assistant/message)
                  (eql turn (getf data :turn)))
          sum (let ((usage (getf data :usage)))
                (if usage
                    (+ (or (getf usage :input-tokens) 0)
                       (or (getf usage :output-tokens) 0)
                       (or (getf usage :cache-read-tokens) 0)
                       (or (getf usage :cache-write-tokens) 0))
                    0))))

(defvar *turn-max-cost* nil
  "Bound by the embedding caller: max priced cost in one turn.

  Cost is computed from the turn's recorded usage and *TURN-PRICES*; reaching
  the cap appends `turn/end' with `:kind :budget :budget :max-cost'.")

(defvar *turn-prices* nil
  "Price plist for *TURN-MAX-COST*: :input/:output/:cache-read/:cache-write,
  in currency units per million tokens.  Missing keys price at zero.")

(defun turn-usage-cost (usage prices)
  "Price one usage plist by PRICES (currency per million tokens)."
  (let ((cost 0.0))
    (flet ((price (key tokens)
             (let ((per-million (getf prices key)))
               (if per-million (* tokens (/ per-million 1000000.0)) 0.0))))
      (when usage
        (incf cost (price :input (or (getf usage :input-tokens) 0)))
        (incf cost (price :output (or (getf usage :output-tokens) 0)))
        (incf cost (price :cache-read (or (getf usage :cache-read-tokens) 0)))
        (incf cost (price :cache-write (or (getf usage :cache-write-tokens) 0)))))
    cost))

(defun %turn-usage-since (session turn from)
  "Values TOKENS, COST, and NEXT-SEQ for TURN's assistant usage after FROM.

The incremental form of %TURN-USED-TOKENS / %TURN-USED-COST: one scan over the
rows the step just appended instead of a full-log decode at every boundary.  The
cost is priced with *TURN-PRICES* as the row is read; the prices are fixed for
the turn."
  (let ((tokens 0)
        (cost 0.0))
    (loop for event across (eikonal.harness.native.session:session-events
                            session from nil :decode t)
          for data = (eikonal.harness.native.session:event-data event)
          when (and (eq (eikonal.harness.native.session:event-type event)
                        :assistant/message)
                    (eql turn (getf data :turn)))
            do (let ((usage (getf data :usage)))
                 (when usage
                   (incf tokens (+ (or (getf usage :input-tokens) 0)
                                   (or (getf usage :output-tokens) 0)
                                   (or (getf usage :cache-read-tokens) 0)
                                   (or (getf usage :cache-write-tokens) 0)))
                   (when *turn-prices*
                     (incf cost (turn-usage-cost usage *turn-prices*))))))
    (values tokens cost (eikonal.harness.native.session:session-next-seq session))))

(defun %turn-elapsed-ms (start)
  (round (* 1000 (- (get-internal-real-time) start))
         internal-time-units-per-second))

(defun %turn-budget-reason (start step-number)
  "The first exhausted budget as a `turn/end' reason plist, or NIL."
  (cond
    ((and *turn-max-steps* (>= step-number *turn-max-steps*))
     (list :kind :budget :budget :max-steps :limit *turn-max-steps*))
    ((and *turn-max-wall-ms*
          (>= (%turn-elapsed-ms start) *turn-max-wall-ms*))
     (list :kind :budget :budget :max-wall-ms
           :limit *turn-max-wall-ms* :elapsed (%turn-elapsed-ms start)))
    (t nil)))

(defgeneric agent-pump-commands (agent)
  (:documentation
   "Apply AGENT's pending input commands on the thread that owns it.

The driver calls this at a step boundary while a turn is running, so a steer,
inject, or cancel reaches the turn in progress instead of waiting for it to
finish.  A call from any thread other than the runner's is a no-op: the mailbox
stays for its own thread (the method lives in RUNNER.LISP)."))

(defmethod agent-pump-commands ((agent agent))
  nil)

(defun %turn (agent)
  "Open one turn, run its steps, and answer whether queued work remains."
  (unless (eq (phase-kind (%agent-phase agent)) :running)
    (%throw-error agent (format nil "agent ~s: turn without driver reservation"
                                (agent-id agent))))
  (let* ((phase (%agent-phase agent))
         (signal (phase-signal phase))
         (session (agent-session agent)))
    (%throw-if-aborted signal)
    (let ((turn (make-turn :number (1+ (phase-turn-number phase))))
          (turn-start (get-internal-real-time)))
      (handler-case (session-append session :turn/start
                                    (list :turn (turn-number turn)))
        (error (condition) (%throw-error agent condition)))
      ;; The durable `turn/start' row is for replay; this notification is for
      ;; plugins that only want a live turn boundary.  A listener failure is
      ;; contained (no error bucket), so it cannot change the turn.
      (agent-dispatch-emit (%agent-dispatch agent) :agent/turn-start
                           (list :agent agent :turn (turn-number turn) :signal signal))
      (setf (phase-turn phase) turn)
      (let ((turn-ends nil)
            (target :next-turn)
            ;; The turn's usage accumulates from the rows each step appends, so
            ;; a long session is linear rather than a full-log decode per step.
            (usage-tokens 0)
            (usage-cost 0.0)
            (usage-cursor (eikonal.harness.native.session:session-next-seq session)))
        ;; An exit that answers NIL leaves the function, as the original's
        ;; `return false' does: the cleanup still appends `turn/end', and the
        ;; epilogue below — which re-arms the driver for another turn — is
        ;; skipped, because no further turn is coming.
        (let ((turn-exit
                (lambda (value)
                  (declare (ignore value))
                  (return-from %turn nil))))
          ;; The cleanup appends `turn/end' on every exit above, and a rejected
          ;; append replaces whatever was in flight, which is the original's
          ;; `finally' contract.
          (unwind-protect
            (handler-case
                (loop
                  ;; HN1.5: let the agent's own thread apply queued input before
                  ;; this step is decided, so steering reaches a running turn.
                  (agent-pump-commands agent)
                  (%throw-if-aborted signal)
                  (multiple-value-bind (tokens cost next)
                      (%turn-usage-since session (turn-number turn) usage-cursor)
                    (incf usage-tokens tokens)
                    (incf usage-cost cost)
                    (setf usage-cursor next))
                  ;; The step/wall budgets are checked before opening another
                  ;; step, so a max turn never makes the (N+1)-th request.
                  (let ((budget (or (%turn-budget-reason turn-start
                                                          (phase-step-number phase))
                                    (and *turn-max-tokens*
                                         (>= usage-tokens *turn-max-tokens*)
                                         (list :kind :budget :budget :max-tokens
                                               :limit *turn-max-tokens*
                                               :used usage-tokens))
                                    (and *turn-max-cost* *turn-prices*
                                         (>= usage-cost *turn-max-cost*)
                                         (list :kind :budget :budget :max-cost
                                               :limit *turn-max-cost*
                                               :used usage-cost)))))
                    (when budget
                      ;; HN1.2: the exhaustion is a recoverable signal.  With
                      ;; no handler the signal returns and the turn ends as it
                      ;; always did; CONTINUE-TURN sets the corresponding limit
                      ;; for the rest of the turn and lets this iteration run.
                      (let ((continued-p
                              (restart-case
                                  (progn
                                    (signal 'turn-budget-exhausted
                                            :agent agent
                                            :turn (turn-number turn)
                                            :reason budget)
                                    nil)
                                (continue-turn (&key max-steps max-tokens
                                                     max-cost max-wall-ms)
                                  :report "Continue the turn past its exhausted budget."
                                  (when max-steps
                                    (setf *turn-max-steps* max-steps))
                                  (when max-tokens
                                    (setf *turn-max-tokens* max-tokens))
                                  (when max-cost
                                    (setf *turn-max-cost* max-cost))
                                  (when max-wall-ms
                                    (setf *turn-max-wall-ms* max-wall-ms))
                                  t))))
                        (unless continued-p
                          (setf turn-ends budget)
                          ;; A budget-exhausted turn stops the driver; it must not
                          ;; re-enter with the same pending inbox message (the
                          ;; max-steps=0 case looped forever).
                          (funcall turn-exit nil)))))
                  (let* ((step (make-step :turn turn
                                          :number (1+ (phase-step-number phase))))
                         (decision (%pre-step agent target
                                              (turn-number turn)
                                              (step-number step))))
                    (when (eq (getf decision :kind) :reject)
                      (setf turn-ends (list :kind :blocked))
                      (funcall turn-exit nil))
                    (when (and turn-ends
                               (zerop (length (getf decision :messages))))
                      (return))
                    ;; A removed waking message, or an enter decision rewritten
                    ;; to empty, still owns the initial turn boundary but spends
                    ;; no model call.
                    (when (and (zerop (phase-step-number phase))
                               (zerop (length (getf decision :messages))))
                      (setf turn-ends (list :kind :completed))
                      (funcall turn-exit nil))
                    (%throw-if-aborted signal)
                    (session-append session :step/start
                                    (list :turn (turn-number turn)
                                          :step (step-number step)))
                    (setf (phase-step phase) step)
                    (let ((step-end nil))
                      (unwind-protect
                           (progn
                             (setf step-end (%step agent decision))
                             (when step-end
                               (setf (step-reason step) step-end))
                             ;; max-tokens is sticky: once any step hits the
                             ;; ceiling, later steps that complete normally must
                             ;; not downgrade the turn outcome.
                             (when (or (null turn-ends)
                                       (not (eq (getf turn-ends :kind) :max-tokens)))
                               (setf turn-ends step-end)))
                        ;; Whatever ended the step — an abort, an internal
                        ;; failure, or the thread termination an image quit
                        ;; performs — the boundary must not leave an assistant
                        ;; tool call unanswered.  The batch settles its own calls
                        ;; on the abort path, but a termination unwinds past that
                        ;; settlement and still runs this cleanup; without the
                        ;; closers the closed turn is rejected by every provider
                        ;; on the next request (2026-11-30: image quit during a
                        ;; tool body left the whole chat session unusable).
                        (handler-case
                            (close-unanswered-tool-calls session
                                                         (turn-number turn)
                                                         (step-number step))
                          (error (condition)
                            ;; The turn is already unwinding; a closer failure
                            ;; must not replace the reason it is unwinding for.
                            ;; Record it instead of dropping it: the event is the
                            ;; durable observation and the signal is the typed
                            ;; notification a caller can bind.
                            (%contain-unreported-failure agent condition
                                                         :boundary :step-cleanup)))
                        (session-append session :step/end
                                        (list :turn (turn-number turn)
                                              :step (step-number step)))))
                    ;; HN1.5: a command that arrived while the step ran (a steer
                    ;; queued in the mailbox) must be visible to the decision
                    ;; below, or the turn would close before the pump saw it.
                    (agent-pump-commands agent)
                    (%throw-if-aborted signal)
                    (when (and turn-ends
                               (zerop (length (inbox-next-step (agent-inbox agent)))))
                      (agent-dispatch-serial (%agent-dispatch agent) :agent/turn-stopping
                                             (list :turn (turn-number turn)
                                                   :signal signal))
                      (%throw-if-aborted signal))
                    (when (and turn-ends
                               (zerop (length (inbox-next-step (agent-inbox agent)))))
                      (return))
                    (setf target :next-step)))
              (error (condition)
                (if (abort-signal-aborted-p signal)
                    (progn
                      (setf turn-ends (list :kind :aborted
                                            :reason (abort-signal-reason signal)))
                      (error condition))
                    ;; Every failure is structured: an LLM-ERROR keeps its
                    ;; facts, and every other HARNESS.ERROR keeps its code.
                    (progn
                      (setf turn-ends
                            (list :kind :error
                                  :error (%turn-error condition)))
                      (%throw-error agent condition)))))
            ;; A thread terminated while the turn was open (an image quit) is
            ;; unwound through here without a condition, so no branch above set
            ;; a reason.  A turn closed as if it completed would hide the
            ;; interruption from the host, so state that it was interrupted.
            (unless turn-ends
              ;; `:interrupted' is the reason a crash tail's synthetic
              ;; `turn/end' carries; it is the shape later reads accept.
              (setf turn-ends (list :kind :interrupted)))
            (setf (turn-reason turn) turn-ends)
            (handler-case (session-append session :turn/end
                                          (list :turn (turn-number turn)
                                                :reason turn-ends))
              (error (condition) (%throw-error agent condition)))
            ;; The matching live boundary.  REASON is the same plist the durable
            ;; row carries (`:kind :completed/:aborted/:error/:max-tokens').
            (agent-dispatch-emit (%agent-dispatch agent) :agent/turn-end
                                 (list :agent agent :turn (turn-number turn)
                                       :reason turn-ends)))
          (unless (inbox-has-pending-p (agent-inbox agent))
            (return-from %turn nil)))
        (setf (phase-signal phase) (make-abort-signal)
              ;; A fresh signal makes a latch set on the old one stale: the live
              ;; driver claims the queue itself.
              (phase-wake-requested phase) nil
              (phase-step phase) nil)
        t))))

;;; ---------------------------------------------------------------------------
;;; One step
;;; ---------------------------------------------------------------------------

(defun %step (agent decision)
  "Run one admitted step, answering its end reason or NIL for a plain continuation."
  (unless (eq (phase-kind (%agent-phase agent)) :running)
    (error 'agent-phase-error :id (agent-id agent) :site "step"))
  (let* ((phase (%agent-phase agent))
         (turn (turn-number (phase-turn phase)))
         (step (step-number (phase-step phase)))
         (signal (phase-signal phase))
         (session (agent-session agent))
         (rendered-prompt (render-prompt (getf decision :assembly)))
         (first-attempt t))
    (%throw-if-aborted signal)
    (loop
      (block attempt
        (let ((prepared (%prepare-request agent turn step signal)))
          (let* ((config (getf prepared :config))
                 (prepared-call (getf prepared :prepared-call))
                 (starts-request-series
                   (and first-attempt (eq (getf decision :starts-request-series) t)))
                 (commits (system-prompt-projection-project
                           (%agent-system-prompt agent) rendered-prompt
                           (make-system-prompt-decision-input
                            :in-history
                            (eq (getf prepared-call :system-prompt-update) :in-history)
                            :starts-series
                            (or starts-request-series
                                (not (eql (%agent-surface-generation agent)
                                          (surface-manager-content-generation
                                           (session-surface session))))
                                (%tools-changed agent (getf (getf decision :assembly)
                                                            :tools)))))))
            (dolist (commit commits)
              (session-append
               session
               (make-message-envelope-event
                'system-message-event :system/message
                (list :turn turn :step step
                      :message (system-prompt-commit-message commit))
                :surface-op (system-prompt-commit-surface-op commit)
                :source-event-seqs
                (system-prompt-commit-source-event-seqs commit))))
            (when first-attempt
              (loop for message across (getf decision :messages)
                    do (session-append session
                                       (make-user-message-event
                                        message :surface-op :append))))
            (setf first-attempt nil)
            (let* ((request (%build-request agent config prepared-call
                                            (getf (getf decision :assembly) :tools)
                                            starts-request-series signal
                                            rendered-prompt))
                   (live (make-assistant-stream-attempt
                          (session-id session)
                          (incf (%agent-attempt-counter agent))
                          (lambda () (incf (%agent-stream-revision agent)))
                          turn step
                          (lambda (frame)
                            (agent-dispatch-emit (%agent-dispatch agent)
                                                 :agent/assistant-stream
                                                 (list :frame frame)))))
                   (started nil))
              ;; First boundary: dispatch the stream and settle it durably.
              ;; The chunks can arrive while the call is still in flight (see
              ;; ADAPTER-STREAM's ON-CHUNK), so the attempt starts on the first one:
              ;; taking the pieces early is the whole point — a panel draws them as
              ;; they land — and a live frame before ATTEMPT-START would be out of
              ;; order.  A call that fails before any chunk leaves STARTED false,
              ;; which is what keeps a dispatch failure from being settled as an
              ;; empty attempt.  The callback itself does not test the signal: it
              ;; runs inside the adapter's dispatch, where an abort would be
              ;; reported as a transport failure instead of as the caller's own.
              (let ((push-chunk (lambda (chunk)
                                  (unless started
                                    (attempt-start live)
                                    (setf started t))
                                  (attempt-push live chunk))))
                (handler-case
                    (progn
                      (let ((stream (if prepared-call
                                        (funcall (getf prepared-call :stream) request
                                                 :on-chunk push-chunk)
                                        (llm-stream (%agent-loop-ctx agent) request
                                                    :on-chunk push-chunk))))
                        (%throw-if-aborted signal)
                        (unless started
                          (attempt-start live)
                          (setf started t))
                        ;; An adapter that honored ON-CHUNK answers an empty vector;
                        ;; one that did not answers the whole one, and this is where
                        ;; those chunks are taken.
                        (loop for chunk across stream
                              do (progn (%throw-if-aborted signal)
                                        (funcall push-chunk chunk)))
                        (%throw-if-aborted signal)))
                  (error (condition)
                    (unless started (error condition))
                    (%settle-failed-attempt agent live request signal condition)
                    (error condition))))
              ;; Second boundary: the terminal reason is authoritative.
              (handler-case
                  (let ((finish (attempt-finish live)))
                    (if (or (eq (getf finish :kind) :error)
                            (eq (getf finish :kind) :aborted))
                        (progn
                          (%settle-attempt agent live turn step)
                          (let ((action (agent-dispatch-waterfall
                                         (%agent-dispatch agent) :agent/request-error
                                         (list :turn turn :step step
                                               :provider (getf request :provider)
                                               :failure (getf finish :failure)
                                               :retry-policy (getf prepared-call :retry-policy)
                                               :signal signal)
                                         (lambda () nil))))
                            (%throw-if-aborted signal)
                            (unless (eq (getf action :kind) :retry)
                              (error (make-llm-error
                                      (getf (getf finish :failure) :message)
                                      (getf (getf finish :failure) :code)
                                      :cause (getf finish :failure))))
                            (return-from attempt nil)))
                        (let* ((usage (attempt-usage live))
                               (message (make-assistant-message
                                         (attempt-blocks live)
                                         (getf request :provider)
                                         (getf request :model)
                                         (attempt-replay-state live))))
                          (attempt-settle
                           live :assistant/message
                           (lambda ()
                             (event-seq
                              (session-append
                               session
                               (make-message-envelope-event
                                'assistant-message-event :assistant/message
                                (append (list :turn turn :step step :message message)
                                        (when usage (list :usage usage))
                                        (list :stream (attempt-stream live)))
                                :surface-op :append)))))
                          (when (eq (getf finish :kind) :max-tokens)
                            (return-from %step (list :kind :max-tokens)))
                          (let ((tool-calls (loop for block in (coerce (message-content message) 'list)
                                                 when (eq (content-block-type block) :tool-call)
                                                   collect (decode-tool-call-block block))))
                            (when (null tool-calls)
                              (return-from %step (list :kind :completed)))
                            (let ((outcome (execute-tool-calls
                                            (%agent-loop-ctx agent) turn step tool-calls signal
                                            (lambda (context)
                                              (inbox-splice (agent-inbox agent) :next-step
                                                            (length (inbox-next-step
                                                                     (agent-inbox agent)))
                                                            0 (vector context)))
                                            (%agent-dispatch-pool agent)
                                            (%agent-step-tool-set agent)
                                            :tool-runtime (%agent-tool-runtime agent)
                                            :agents (%agent-registry agent))))
                              (return-from %step
                                (if (getf outcome :concluded)
                                    (list :kind :completed)
                                    nil)))))))
                (error (condition)
                  (unless (attempt-ended-p live) (attempt-abandon live))
                  (error condition)))))))))
  nil)

(defun %settle-attempt (agent live turn step)
  "Durably record that one attempt produced no message, and publish its settlement."
  (let ((session (agent-session agent)))
    (attempt-settle live :assistant/attempt
                    (lambda ()
                      (event-seq (session-append session :assistant/attempt
                                                 (list :turn turn :step step
                                                       :stream (attempt-stream live))))))))

(defun %settle-failed-attempt (agent live request signal cause)
  "Settle LIVE's durable account after its stream failed, then re-signal CAUSE.

A cancellation keeps whatever the model already said: an interrupted message is
recorded when any text or reasoning survived, and a bare attempt record otherwise.
A rejected settlement and the stream failure are reported together, because the
original throws both as one aggregate."
  (let ((session (agent-session agent))
        (turn (attempt-turn live))
        (step (attempt-step live)))
    (handler-case
        (if (abort-signal-aborted-p signal)
            (let ((content (attempt-interrupted-blocks live)))
              (if (plusp (length content))
                  (let ((usage (attempt-usage live)))
                    (attempt-settle
                     live :assistant/message
                     (lambda ()
                       (event-seq
                        (session-append
                         session
                         (make-message-envelope-event
                          'assistant-message-event :assistant/message
                          (append (list :turn turn :step step
                                        :message (make-assistant-message
                                                  content
                                                  (getf request :provider)
                                                  (getf request :model)
                                                  (attempt-replay-state live))
                                        :interrupted t)
                                  (when usage (list :usage usage))
                                  (list :stream (attempt-stream live)))
                          :surface-op :append))))))
                  (%settle-attempt agent live turn step)))
            (%settle-attempt agent live turn step))
      (error (settlement)
        (error 'stream-settlement-error :failure cause :settlement settlement)))))

;;; ---------------------------------------------------------------------------
;;; Request resolution
;;; ---------------------------------------------------------------------------

(defun %prepare-request (agent turn step signal)
  "Resolve the request configuration and bind its adapter, as `(:CONFIG … …)'.

A loop instance starts from its declared route, restoring only an explicit effort
owned by that exact model; later steps re-resolve marked defaults."
  (let* ((session (agent-session agent))
         (persisted-header (session-request-header session))
         (persisted-config (getf persisted-header :config))
         (options (agent-options agent))
         (route-provider (or (agent-options-provider options) ""))
         (route-model (or (agent-options-model options) ""))
         (persisted-effort
           (when (and (equal (getf persisted-config :provider) route-provider)
                      (equal (getf persisted-config :model) route-model)
                      (not (eq (getf (getf persisted-header :adapter-defaults)
                                     :reasoning-effort)
                               t)))
             (getf persisted-config :reasoning-effort)))
         (reasoning-effort (or (agent-options-reasoning-effort options) persisted-effort))
         (max-tokens (agent-options-max-tokens options))
         (seed-config (if (and (%agent-request-header-logged agent) persisted-header)
                          (%request-proposal persisted-header)
                          (append (list :provider route-provider :model route-model)
                                  (when reasoning-effort
                                    (list :reasoning-effort reasoning-effort))
                                  (when max-tokens (list :max-tokens max-tokens)))))
         (proposed-config (agent-dispatch-waterfall
                           (%agent-dispatch agent) :agent/request
                           (list :turn turn :step step :signal signal)
                           (lambda () seed-config))))
    (%throw-if-aborted signal)
    (unless (and (getf proposed-config :provider) (getf proposed-config :model))
      (error 'missing-agent-route-error :id (agent-id agent)))
    (multiple-value-bind (config prepared-call)
        (handler-case
            (let ((prepared (llm-prepare-call (%agent-loop-ctx agent) proposed-config signal)))
              (values (getf prepared :config) prepared))
          (llm-error (condition)
            ;; Middleware may serve an unregistered route; terminal dispatch still
            ;; requires an adapter.
            (if (equal (harness.error.code condition) "NO_ADAPTER")
                (values proposed-config nil)
                (error condition))))
      (%throw-if-aborted signal)
      (if prepared-call
          (list :config config :prepared-call prepared-call)
          (list :config config)))))

(defun %version-label (text)
  "A short stable label for TEXT: the first 16 hex digits of its SHA-256."
  (subseq (sha256-hex text) 0 16))

(defun %request-versions (config header rendered-prompt)
  "The prompt, tool, and model labels of one resolved request.

The prompt label digests RENDERED-PROMPT, the tool label digests the canonical
tool declarations the header carries, and the model label names the route."
  (list :prompt-version (%version-label (or rendered-prompt ""))
        :tools-version
        (%version-label
         (json-stringify (or (getf header :tools) (vector))))
        :model-version (format nil "~a/~a"
                               (getf config :provider)
                               (getf config :model))))

(defun %build-request (agent config prepared-call tools starts-request-series signal
                       rendered-prompt)
  "Log the resolved envelope and derive a frozen request from the admitted surface.

RENDERED-PROMPT is the prompt this step resolved; its label is recorded beside
the tool and model labels when any of the three changed."
  (let* ((session (agent-session agent))
         (surface-generation (surface-manager-content-generation (session-surface session)))
         (header (canonical-header
                  (append (list :config config)
                          (when prepared-call
                            (list :adapter-defaults (getf prepared-call :adapter-defaults)))
                          (when (and tools (plusp (length tools)))
                            (list :tools tools)))))
         (baseline (session-request-header session))
         (starts-series (or starts-request-series
                            (not (eql (%agent-surface-generation agent)
                                      surface-generation)))))
    (cond
      ((not (%agent-request-header-logged agent))
       (session-append session :request/header
                       (list :header header
                             :reason (if (null baseline) :initial :resume)))
       (setf (%agent-request-header-logged agent) t))
      ((or (null baseline) (not (header-equals baseline header)))
       (session-append session :request/header
                       (list* :header header :reason :change
                              (when starts-series (list :starts-series t)))))
      (starts-series
       (session-append session :request/header (list :header header :reason :series))))
    (setf (%agent-surface-generation agent) surface-generation)

    (let* ((context-window (getf (getf prepared-call :context) :context-window))
           (system-prompt-update (getf prepared-call :system-prompt-update))
           (request-context (append (list :provider (getf config :provider)
                                          :model (getf config :model))
                                    (when context-window
                                      (list :context-window context-window))
                                    (when system-prompt-update
                                      (list :system-prompt-update system-prompt-update))))
           (previous (session-request-context session)))
      (when (or (not (equal (getf previous :provider) (getf request-context :provider)))
                (not (equal (getf previous :model) (getf request-context :model)))
                (not (equal (getf previous :context-window)
                            (getf request-context :context-window)))
                (not (equal (getf previous :system-prompt-update)
                            (getf request-context :system-prompt-update))))
        (session-append session :request/context request-context)))
    (let ((versions (%request-versions config header rendered-prompt)))
      (unless (equal versions (%agent-request-versions agent))
        (session-append session :request/versions versions)
        (setf (%agent-request-versions agent) versions)))
    (%throw-if-aborted signal)
    (mark-agent-loop-request
     (append (copy-list (getf header :config))
             (list :messages (session-derive-messages session))
             (when (getf header :tools)
               (list :tools (getf header :tools)))
             (list :tool-history (session-tool-history session))
             (list :session-id (session-id session)
                   :signal signal)))))
