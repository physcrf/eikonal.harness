;;;; runner.lisp --- the agent thread and its command mailbox
;;;;
;;;; HN1.5: the execution model's target is an agent thread plus a command
;;;; mailbox.  Other threads do not touch an agent's durable inbox or session
;;;; log directly; they submit a command, and the agent's own thread applies it
;;;; in order.  A command answers an AGENT-TICKET the submitter can wait on,
;;;; with an optional timeout.  A rejected command re-signals on the waiting
;;;; thread, so a failure never dies on a thread nobody watches.
;;;;
;;;; Commands:
;;;;
;;;;   :call    run a thunk on the agent thread (a turn driver's work)
;;;;   :steer   submit steering input for the nearest step
;;;;   :inject  queue model-facing context for the next pre-step
;;;;   :cancel  clear queued work and abort the active activity
;;;;
;;;; Input commands (:steer, :inject, :cancel) can also be applied by
;;;; AGENT-PUMP-COMMANDS at a driver's step boundary while a :call is running,
;;;; so they reach a running turn instead of waiting for it to finish.
;;;;
;;;; A runner is created lazily, one per agent, and stopped by that agent's
;;;; disposal.  Stopping is not preemptive: the commands already queued run,
;;;; then the thread exits.  An activity a caller needs to stop is aborted with
;;;; the agent's abort-signal (see docs/cancellation.md), not by killing the
;;;; thread.

(in-package #:eikonal.harness.native.agent-loop)

;;; ---------------------------------------------------------------------------
;;; Tickets
;;; ---------------------------------------------------------------------------

(defstruct (agent-ticket (:constructor %make-agent-ticket)
                         (:copier nil))
  "The settlement a submitted command answers.

STATE is :PENDING, :FULFILLED, or :REJECTED.  VALUES is the list of a
fulfilment's multiple values; ERROR is the rejection.  LOCK guards all of them
and QUEUE wakes the waiters."
  (lock (eikonal.harness.threads:make-mutex :name "agent ticket") :read-only t)
  (queue (eikonal.harness.threads:make-waitqueue :name "agent ticket")
         :read-only t)
  (state :pending)
  (values nil)
  (error nil))

(defun make-agent-ticket ()
  "Return one unsettled ticket."
  (%make-agent-ticket))

(defun agent-ticket-done-p (ticket)
  "Whether TICKET has settled, either way."
  (not (eq (agent-ticket-state ticket) :pending)))

(defun %agent-ticket-settle (ticket state values error)
  "Record the first settlement of TICKET and wake its waiters."
  (when ticket
    (eikonal.harness.threads:with-mutex ((agent-ticket-lock ticket))
      (when (eq (agent-ticket-state ticket) :pending)
        (setf (agent-ticket-state ticket) state
              (agent-ticket-values ticket) values
              (agent-ticket-error ticket) error)
        (eikonal.harness.threads:condition-broadcast (agent-ticket-queue ticket)))))
  ticket)

(defun agent-ticket-wait (ticket &key timeout)
  "Wait for TICKET, answering `(VALUES SETTLED-P VALUES-LIST)'.

SETTLED-P is NIL when TIMEOUT elapsed before settlement; the ticket is left as
it was and may be waited again.  A :REJECTED ticket re-signals its condition on
the waiting thread.  A :FULFILLED ticket answers the thunk's multiple values as
VALUES-LIST."
  (let ((deadline (and timeout
                       (+ (get-internal-real-time)
                          (round (* timeout internal-time-units-per-second)))))
        (state nil)
        (values nil)
        (error nil))
    (eikonal.harness.threads:with-mutex ((agent-ticket-lock ticket))
      (loop
        (unless (eq (agent-ticket-state ticket) :pending)
          (setf state (agent-ticket-state ticket)
                values (agent-ticket-values ticket)
                error (agent-ticket-error ticket))
          (return))
        (if deadline
            (let ((remaining (/ (- deadline (get-internal-real-time))
                                (float internal-time-units-per-second))))
              (when (<= remaining 0)
                (return))
              (eikonal.harness.threads:condition-wait
               (agent-ticket-queue ticket) (agent-ticket-lock ticket)
               :timeout remaining))
            (eikonal.harness.threads:condition-wait
             (agent-ticket-queue ticket) (agent-ticket-lock ticket)))))
    (cond
      ((null state) (values nil nil))
      ((eq state :rejected) (error error))
      (t (values t values)))))

;;; ---------------------------------------------------------------------------
;;; Commands
;;; ---------------------------------------------------------------------------

(defstruct (agent-command (:constructor make-agent-command (kind &key payload ticket))
                          (:copier nil))
  "One command a submitter places in an agent's mailbox.

KIND is :CALL or one of the input kinds (:STEER, :INJECT, :CANCEL).  PAYLOAD is
the thunk for :CALL, the message for :STEER/:INJECT, or the `(cause options)'
list for :CANCEL.  TICKET, when non-NIL, receives the settlement."
  (kind :call :read-only t)
  (payload nil :read-only t)
  (ticket nil :read-only t))

(defun %input-command-kind-p (kind)
  (member kind '(:send :steer :inject :cancel)))

;;; ---------------------------------------------------------------------------
;;; The runner
;;; ---------------------------------------------------------------------------

(defstruct (agent-runner (:constructor %make-agent-runner (agent name)))
  "One agent's thread and command mailbox."
  (agent nil :read-only t)
  (name "dsh agent" :read-only t)
  (lock (eikonal.harness.threads:make-mutex :name "agent runner mail")
        :read-only t)
  (queue (eikonal.harness.threads:make-waitqueue :name "agent runner mail")
         :read-only t)
  ;; Oldest first.  A mailbox is short, so the append is not a hot path.
  (commands '())
  (thread nil)
  (state :starting))

(defvar *agent-runners* (make-hash-table :test #'eq)
  "The live runner for each agent, keyed by identity.")

(defvar *agent-runners-lock*
  (eikonal.harness.threads:make-mutex :name "agent runners")
  "Guards *AGENT-RUNNERS*; a runner's own lock guards its mailbox only.")

(defun find-agent-runner (agent)
  "AGENT's runner while it is live, or NIL.

A runner whose thread is stopping is not handed out: the caller gets a fresh
one instead of commands that would never run."
  (eikonal.harness.threads:with-mutex (*agent-runners-lock*)
    (let ((runner (gethash agent *agent-runners*)))
      (when (and runner (not (eq (agent-runner-state runner) :stopping)))
        runner))))

(defun registered-agent-runner (agent)
  "The runner registered for AGENT, even one already stopping, or NIL."
  (eikonal.harness.threads:with-mutex (*agent-runners-lock*)
    (gethash agent *agent-runners*)))

(defun %runner-enqueue (runner command)
  "Put COMMAND in RUNNER's mailbox and wake its thread."
  (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
    (setf (agent-runner-commands runner)
          (append (agent-runner-commands runner) (list command)))
    (eikonal.harness.threads:condition-broadcast (agent-runner-queue runner)))
  command)

(defun %runner-dequeue (runner)
  "Wait for RUNNER's next command, or answer NIL once stopping and drained."
  (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
    (loop
      (when (agent-runner-commands runner)
        (return (pop (agent-runner-commands runner))))
      (when (eq (agent-runner-state runner) :stopping)
        (return nil))
      (eikonal.harness.threads:condition-wait
       (agent-runner-queue runner) (agent-runner-lock runner)))))

(defun agent-runner-busy-p (agent)
  "Whether AGENT's runner still has a command queued."
  (let ((runner (registered-agent-runner agent)))
    (and runner
         (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
           (agent-runner-commands runner)))))

(defun %runner-take-input (runner)
  "Remove and answer RUNNER's oldest pending input command, or NIL.

Taking one at a time lets the pump apply it before looking at the next: an
applied input may itself open a turn, and that turn's own pump must still see
the commands behind it at the next step boundary."
  (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
    (let ((front '())
          (rest (agent-runner-commands runner)))
      (loop while rest
            for command = (pop rest)
            do (if (%input-command-kind-p (agent-command-kind command))
                   (progn
                     (setf (agent-runner-commands runner)
                           (nconc (nreverse front) rest))
                     (return command))
                   (push command front))))))

(defun %runner-apply-input (runner command)
  "Apply one input COMMAND on RUNNER's thread."
  (let ((agent (agent-runner-agent runner))
        (kind (agent-command-kind command))
        (payload (agent-command-payload command))
        (ticket (agent-command-ticket command)))
    (handler-case
        (progn
          (case kind
            (:send (%agent-send-direct agent (first payload) (second payload)
                                       (third payload)))
            (:steer (agent-steer agent payload))
            (:inject (agent-inject agent payload))
            (:cancel (%agent-cancel-direct agent (first payload) (second payload))))
          (%agent-ticket-settle ticket :fulfilled nil nil))
      (error (condition)
        (%agent-ticket-settle ticket :rejected nil condition)))))

(defun %runner-call (runner command)
  "Run one :CALL COMMAND's thunk on RUNNER's thread and settle its ticket."
  (let ((ticket (agent-command-ticket command))
        (thunk (agent-command-payload command)))
    (handler-case
        (%agent-ticket-settle
         ticket :fulfilled (multiple-value-list (funcall thunk)) nil)
      (error (condition)
        (%agent-ticket-settle ticket :rejected nil condition)))))

(defun %runner-apply (runner command)
  "Apply COMMAND on RUNNER's thread."
  (if (eq (agent-command-kind command) :call)
      (%runner-call runner command)
      (%runner-apply-input runner command))
  nil)

(defun %runner-loop (runner)
  "Drain RUNNER's mailbox until it is stopping and empty."
  (unwind-protect
       (loop
         (let ((command (%runner-dequeue runner)))
           (when (null command)
             (return))
           (%runner-apply runner command)))
    (setf (agent-runner-state runner) :stopped)
    (eikonal.harness.threads:with-mutex (*agent-runners-lock*)
      (when (eq (gethash (agent-runner-agent runner) *agent-runners*) runner)
        (remhash (agent-runner-agent runner) *agent-runners*)))))

(defun ensure-agent-runner (agent &key name)
  "Return AGENT's runner, starting its thread when it has none.

AGENT must be an agent: the runner is the only thread that may write its inbox
and session log.  NAME defaults to a thread name derived from the agent id."
  (unless (typep agent 'agent)
    (error 'type-error :datum agent :expected-type 'agent))
  (eikonal.harness.threads:with-mutex (*agent-runners-lock*)
    (let ((runner (gethash agent *agent-runners*)))
      (when (and runner (not (eq (agent-runner-state runner) :stopping)))
        (return-from ensure-agent-runner runner))
      (let* ((name (or name
                       (format nil "dsh agent ~a" (agent-id agent))))
             (runner (%make-agent-runner agent name)))
        (setf (agent-runner-thread runner)
              (eikonal.harness.threads:make-thread
               (lambda () (%runner-loop runner))
               :name name))
        (setf (gethash agent *agent-runners*) runner)
        runner))))

(defun agent-runner-stop (runner &key (wait t) (timeout 5) drain)
  "Stop RUNNER after its queued commands run.

Sets :STOPPING and wakes the mailbox.  With DRAIN, commands already queued run
first; otherwise they are dropped and their tickets are rejected.  When WAIT is
true and this is not the runner's own thread, wait up to TIMEOUT seconds for the
thread to exit.  Answer the runner."
  (let ((dropped '()))
    (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
      (unless drain
        (setf dropped (agent-runner-commands runner)
              (agent-runner-commands runner) '()))
      (setf (agent-runner-state runner) :stopping)
      (eikonal.harness.threads:condition-broadcast (agent-runner-queue runner)))
    (dolist (command dropped)
      (%agent-ticket-settle
       (agent-command-ticket command) :rejected nil
       (make-condition 'simple-error
                       :format-control "agent runner ~a was stopped"
                       :format-arguments (list (agent-runner-name runner))))))
  (when (and wait
             (not (eq (eikonal.harness.threads:current-thread)
                      (agent-runner-thread runner))))
    (eikonal.harness.threads:join-thread
     (agent-runner-thread runner)
     :timeout (or timeout 5)
     :default :timeout))
  runner)

(defun stop-agent-runner (agent &key (wait t) (timeout 5))
  "Stop AGENT's runner, when it has one.  Answers the runner or NIL."
  (let ((runner (find-agent-runner agent)))
    (when runner
      (agent-runner-stop runner :wait wait :timeout timeout))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(defun agent-runner-cancel (runner cause &optional options)
  "Cancel RUNNER's agent without leaving its thread.

Aborts the active activity immediately — a cancellation arrives from a UI or a
supervisor thread and must not wait for a step boundary — then drops the
commands already queued unless OPTIONS says :KEEP-INBOX, and queues the durable
inbox clear for the agent thread.  A dropped :CALL ticket is rejected, so a
waiter never blocks on a turn that will not run; a dropped input command settles
fulfilled, because the caller asked for this cancellation.  Answer NIL."
  (let ((dropped '()))
    (unless (%cancel-keeps-inbox-p options)
      (eikonal.harness.threads:with-mutex ((agent-runner-lock runner))
        (setf dropped (agent-runner-commands runner)
              (agent-runner-commands runner) '())))
    (let* ((agent (agent-runner-agent runner))
           (phase (%agent-phase agent)))
      (unless (eq (phase-kind phase) :idle)
        (abort-signal-abort (phase-signal phase) cause)))
    (dolist (command dropped)
      (let ((ticket (agent-command-ticket command))
            (kind (agent-command-kind command)))
        (if (eq kind :call)
            (%agent-ticket-settle
             ticket :rejected nil
             (make-condition 'simple-error
                             :format-control "agent command ~s was cancelled"
                             :format-arguments (list kind)))
            (%agent-ticket-settle ticket :fulfilled nil nil))))
    (when (member (agent-runner-state runner) '(:stopping :stopped))
      (return-from agent-runner-cancel nil))
    (%runner-enqueue
     runner
     (make-agent-command :cancel :payload (list cause options)))
    nil))

(defmethod agent-cancel ((agent react-loop-agent) cause &optional options)
  "Clear queued work and abort the active activity.

HN1.5.2: when AGENT has a runner and the caller is not its thread, the abort is
immediate and the durable work (dropping queued commands and clearing the inbox)
is serialized through the agent thread; the caller's thread never writes the
session log.  On the runner thread, or for an agent without a runner, it runs
inline as before."
  (let ((runner (registered-agent-runner agent)))
    (if (and runner
             (not (eq (eikonal.harness.threads:current-thread)
                      (agent-runner-thread runner))))
        (agent-runner-cancel runner cause options)
        (%agent-cancel-direct agent cause options))))

(defmethod agent-when-idle ((agent react-loop-agent))
  "Whether no active driver, maintenance task, or queued command remains."
  (and (eq (phase-kind (%agent-phase agent)) :idle)
       (not (agent-runner-busy-p agent))))

(defmethod agent-run-maintenance ((agent react-loop-agent) task)
  "Run TASK on AGENT's thread; another thread's call is serialized through the mailbox.

A busy agent still signals AGENT-BUSY-ERROR synchronously, as the contract says;
only a genuinely idle agent accepts the cross-thread call."
  (let ((runner (registered-agent-runner agent)))
    (if (and runner
             (not (member (agent-runner-state runner) '(:stopping :stopped)))
             (not (eq (eikonal.harness.threads:current-thread)
                      (agent-runner-thread runner))))
        (if (agent-when-idle agent)
            (multiple-value-bind (settled values)
                (agent-ticket-wait
                 (agent-runner-call
                  runner
                  (lambda () (%agent-run-maintenance-direct agent task))))
              (if settled (values-list values) (values)))
            (error 'agent-busy-error :id (agent-id agent)))
        (%agent-run-maintenance-direct agent task))))

(defmethod agent-send ((agent react-loop-agent) message target wakeup)
  "Route MESSAGE to AGENT's inbox, through its mailbox when another thread owns it.

An off-thread send is enqueued as a :SEND command and returns at once; the
agent's thread applies it (at a driving boundary when a turn is already
running).  This keeps the session log single-writer without blocking a sender
that the target may itself be waiting on.

A waking send to an idle agent is the exception: it opens a turn, and the
caller waits for that turn to finish, which is the synchronous driver's
contract.  On the agent's thread, or without a runner, it enqueues directly."
  (let ((runner (registered-agent-runner agent)))
    (cond
      ((null runner)
       (%agent-send-direct agent message target wakeup))
      ((eq (eikonal.harness.threads:current-thread) (agent-runner-thread runner))
       (%agent-send-direct agent message target wakeup))
      ((member (agent-runner-state runner) '(:stopping :stopped))
       nil)
      ((and wakeup (agent-when-idle agent))
       (multiple-value-bind (settled values)
           (agent-ticket-wait
            (agent-runner-call
             runner
             (lambda () (%agent-send-direct agent message target wakeup))))
         (if settled (values-list values) (values))))
      (t
       (%runner-enqueue runner
                        (make-agent-command :send
                                            :payload (list message target wakeup)))
       nil))))

;;; ---------------------------------------------------------------------------
;;; Submission
;;; ---------------------------------------------------------------------------

(defun agent-runner-call (runner thunk)
  "Run THUNK on RUNNER's thread and answer its ticket.

The ticket's fulfilment answers the thunk's multiple values; a rejection
carries the condition it signalled."
  (let ((ticket (make-agent-ticket)))
    (%runner-enqueue runner
                     (make-agent-command :call :payload thunk :ticket ticket))
    ticket))

(defun agent-runner-steer (runner message)
  "Submit MESSAGE as steering input on RUNNER's thread; answer its ticket."
  (let ((ticket (make-agent-ticket)))
    (%runner-enqueue runner
                     (make-agent-command :steer :payload message :ticket ticket))
    ticket))

(defun agent-runner-inject (runner message)
  "Queue MESSAGE as model-facing context on RUNNER's thread; answer its ticket."
  (let ((ticket (make-agent-ticket)))
    (%runner-enqueue runner
                     (make-agent-command :inject :payload message :ticket ticket))
    ticket))

(defmethod agent-pump-commands ((agent react-loop-agent))
  (let ((runner (find-agent-runner agent)))
    (when (and runner
               (eq (eikonal.harness.threads:current-thread)
                   (agent-runner-thread runner)))
      (loop for command = (%runner-take-input runner)
            while command
            do (%runner-apply-input runner command))))
  nil)
