;;;; errors.lisp --- the refusals the loop signals on its own behalf
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop's plain `throw new Error("…")' sites.
;;;;
;;;; The original throws an undifferentiated `Error' at every one of them, so
;;;; the only thing a caller can match is the wording.  Each refusal the loop
;;;; authors therefore gets a condition class here, and the reports reproduce
;;;; that wording exactly: the text is what a surface renders and what
;;;; EIKONAL.HARNESS.LLM.LLM's ERROR-CHAIN walks into a `turn/end' failure.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  AGENT-LOOP-ERROR-CODE is the
;;;;     programmatic tag, on the pattern HARNESS.ERROR.CODE already set; no
;;;;     caller parses a report.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     Six of the refusals name a value the caller needs — an agent id, a
;;;;     session id, an offending option — so that value is a slot and the
;;;;     report is computed from it, which is EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE's
;;;;     reading: one place a message can be wrong instead of two.
;;;;
;;;;   Two re-signals are deliberately outside the family
;;;;     `%THROW-IF-ABORTED' and `%THROW-ERROR' re-signal a value that a caller
;;;;     or a listener supplied, wrapping a non-condition in `(error "~a" …)'.
;;;;     The loop did not author those failures, so filing them under this
;;;;     family would classify a foreign error by where it happened to pass.
;;;;
;;;;   The settlement aggregate carries its two failures as slots
;;;;     `AggregateError' with an `errors' list becomes one condition with a
;;;;     reader per member, since the two members are the one shape this
;;;;     aggregate ever has.

(in-package #:eikonal.harness.native.agent-loop)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition agent-loop-error (error)
  ((code :initarg :code :reader agent-loop-error-code))
  (:documentation
   "Base for every refusal the agent loop authors itself.

CODE is the stable machine-readable tag — `:NOT-ACTIVE', `:INVALID-PHASE' — and
is what a caller routes on.  Every subclass reports the wording the original
threw, so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (agent-loop-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The loop's own activity
;;; ---------------------------------------------------------------------------

(define-condition inactive-agent-loop-error (agent-loop-error)
  ()
  (:default-initargs :code :not-active)
  (:documentation
   "The factory no longer accepts lifecycles, or is tearing down under one.

One class for both spellings because it is one refusal: the original refuses a
create, a resume, or a configured-agent startup outright with this text, and
aborts an in-flight setup with the same text when teardown begins beneath it.
So a caller that catches this catches the refusal however it arrives.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "agent loop is not active" stream))))

(define-condition agent-busy-error (agent-loop-error)
  ((id :initarg :id :reader agent-busy-error-id))
  (:default-initargs :code :busy)
  (:documentation
   "A maintenance task was started on an agent that is not idle.")
  (:report (lambda (condition stream)
             (format stream "agent ~s already has active work"
                     (agent-busy-error-id condition)))))

(define-condition agent-phase-error (agent-loop-error)
  ((id :initarg :id :reader agent-phase-error-id)
   (site :initarg :site :reader agent-phase-error-site))
  (:default-initargs :code :invalid-phase)
  (:documentation
   "A turn boundary or a step was entered outside the running phase.

SITE names the entry point — `pre-step' or `step' — because two refusals differ
only there, and a caller that catches this needs to know which one it reached.")
  (:report (lambda (condition stream)
             (format stream "agent ~s: ~a outside running phase"
                     (agent-phase-error-id condition)
                     (agent-phase-error-site condition)))))

;;; ---------------------------------------------------------------------------
;;; Constructing one lifecycle
;;; ---------------------------------------------------------------------------

(define-condition missing-agent-driver-error (agent-loop-error)
  ((id :initarg :id :reader missing-agent-driver-error-id))
  (:default-initargs :code :missing-driver)
  (:documentation
   "A lifecycle reached its publication boundary without a driver.

An invariant rather than a caller's mistake: the lifecycle body is what
constructs the driver, so this fires only when that body is wrong.")
  (:report (lambda (condition stream)
             (format stream "agent ~s lifecycle did not construct its driver"
                     (missing-agent-driver-error-id condition)))))

(define-condition unconfigured-persistence-error (agent-loop-error)
  ()
  (:default-initargs :code :persistence-unconfigured)
  (:documentation
   "A resume was requested with no persistence backend mounted.

The remedy is a deployment change rather than a retry, which is why the report
names the package that supplies one.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "cannot resume: session persistence is not configured (load a dsh-session-persistence backend)"
                           stream))))

(define-condition missing-agent-route-error (agent-loop-error)
  ((id :initarg :id :reader missing-agent-route-error-id))
  (:default-initargs :code :missing-route)
  (:documentation
   "A request resolved to a configuration naming no provider or no model.

Signalled after the `agent/request' waterfall, so a listener that supplies both
never sees it.")
  (:report (lambda (condition stream)
             (format stream "agent ~s has no provider/model: set AgentOptions.provider and AgentOptions.model or supply both via the agent/request waterfall"
                     (missing-agent-route-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; Refusing a configuration
;;; ---------------------------------------------------------------------------

(define-condition invalid-tool-call-cap-error (agent-loop-error)
  ((value :initarg :value :initform nil :reader invalid-tool-call-cap-error-value))
  (:default-initargs :code :invalid-max-parallel-tool-calls)
  (:documentation
   "The deployment's scheduler cap is not a positive integer.

The value is carried because it is the only thing that says which of the two
schemas admitted it; the report states the rule instead, as the original does.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "maxParallelToolCalls must be a positive integer" stream))))

(define-condition invalid-max-tokens-error (agent-loop-error)
  ((value :initarg :value :initform nil :reader invalid-max-tokens-error-value))
  (:default-initargs :code :invalid-max-tokens)
  (:documentation
   "An output-token cap is one a provider could not receive exactly.

A ratio, a float, a non-positive count, and a count past the safe-integer range
all reach a provider as something other than what the caller wrote.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "agent maxTokens must be a positive safe integer" stream))))

(define-condition conflicting-agent-identity-error (agent-loop-error)
  ((id :initarg :id :reader conflicting-agent-identity-error-id))
  (:default-initargs :code :conflicting-identity)
  (:documentation
   "One configured agent row states both a fresh and a resumed session identity.")
  (:report (lambda (condition stream)
             (format stream "agent ~s: sessionId and resumeSessionId are mutually exclusive"
                     (conflicting-agent-identity-error-id condition)))))

(define-condition duplicate-agent-identity-error (agent-loop-error)
  ((first :initarg :first :reader duplicate-agent-identity-error-first)
   (id :initarg :id :reader duplicate-agent-identity-error-id)
   (identity :initarg :identity :reader duplicate-agent-identity-error-identity))
  (:default-initargs :code :duplicate-identity)
  (:documentation
   "Two configured agent rows name one exact session identity.

Both labels are carried, because the collision is the pair rather than either row
on its own.")
  (:report (lambda (condition stream)
             (format stream "agents ~s and ~s use duplicate exact session identity ~a"
                     (duplicate-agent-identity-error-first condition)
                     (duplicate-agent-identity-error-id condition)
                     (duplicate-agent-identity-error-identity condition)))))

;;; ---------------------------------------------------------------------------
;;; One stream attempt
;;; ---------------------------------------------------------------------------

(define-condition stream-settlement-error (agent-loop-error)
  ((failure :initarg :failure :reader stream-settlement-error-failure)
   (settlement :initarg :settlement :reader stream-settlement-error-settlement))
  (:default-initargs :code :stream-settlement)
  (:documentation
   "The assistant stream failed and the settlement that would have recorded it
was rejected in turn, so neither the failure nor the attempt has a durable
account.

The original builds an `AggregateError' over both; the two members become two
readers here, since a condition reports one message and this aggregate always
has exactly these two.")
  (:report (lambda (condition stream)
             (format stream "Assistant stream failed and its durable settlement was rejected: ~a; settlement: ~a"
                     (stream-settlement-error-failure condition)
                     (stream-settlement-error-settlement condition)))))

;;; ---------------------------------------------------------------------------
;;; The inbox and its log
;;; ---------------------------------------------------------------------------

(define-condition duplicate-pending-message-error (agent-loop-error)
  ((id :initarg :id :reader duplicate-pending-message-error-id))
  (:default-initargs :code :duplicate-pending-message)
  (:documentation
   "One message identity would be pending twice in the same queue.")
  (:report (lambda (condition stream)
             (format stream "message ~s is already pending"
                     (duplicate-pending-message-error-id condition)))))

(define-condition invalid-inbox-splice-error (agent-loop-error)
  ()
  (:default-initargs :code :invalid-splice)
  (:documentation
   "A splice names a target, a start, or a removed count the queue cannot reach.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "invalid inbox splice" stream))))

(define-condition invalid-persisted-splice-error (agent-loop-error)
  ((seq :initarg :seq :reader invalid-persisted-splice-error-seq)
   (cause :initarg :cause :reader invalid-persisted-splice-error-cause))
  (:default-initargs :code :invalid-persisted-splice)
  (:documentation
   "A splice already in the log could not be folded, so the pending queues this
replay would reconstruct are refused rather than half-built.

CAUSE is the fold's own refusal, kept as a condition because that is where the
detail lives: the report states which sequence and what failed, and a caller
that wants more walks the cause.")
  (:report (lambda (condition stream)
             (format stream "invalid persisted inbox splice at session seq ~a: ~a"
                     (invalid-persisted-splice-error-seq condition)
                     (invalid-persisted-splice-error-cause condition)))))

(define-condition inactive-inbox-error (agent-loop-error)
  ((session-id :initarg :session-id :reader inactive-inbox-error-session-id))
  (:default-initargs :code :inbox-not-active)
  (:documentation
   "The standard inbox projection is not registered for the session being read.

The report says `agent' because the original does, while the slot holds the
session identity the original also passes.")
  (:report (lambda (condition stream)
             (format stream "agent ~s cannot read inbox state: its projection registration is not active"
                     (inactive-inbox-error-session-id condition)))))

;;; ---------------------------------------------------------------------------
;;; A contained driver failure (P4)
;;; ---------------------------------------------------------------------------
;;; The driver boundary contains every failure so one agent cannot take the
;;; process down.  A failure %THROW-ERROR already reported is contained
;;; silently; one that escapes the turn's cleanup, or a turn boundary entered
;;; before its handler ran, used to become NIL with no record at all.  This plain
;;; CONDITION is the notification for that second kind: SIGNALled beside the
;;; `agent/error' record so a handler can observe the containment, while the
;;; default keeps the containment (an unhandled SIGNAL returns).

(define-condition agent-failure-contained (condition)
  ((turn :initarg :turn :initform nil :reader agent-failure-contained-turn)
   (step :initarg :step :initform nil :reader agent-failure-contained-step)
   (boundary :initarg :boundary :initform :driver :reader agent-failure-contained-boundary)
   (failure :initarg :failure :reader agent-failure-contained-failure))
  (:documentation
   "A failure escaped a turn boundary without having been reported, and the
driver contained it.

BOUNDARY is `:driver' for a failure that escaped %KICK's loop (for example a
rejected `step/end' append in the turn's cleanup) and `:step-cleanup' for a
failure of the unanswered-tool-call closer.  FAILURE is the original condition.
A plain CONDITION rather than an ERROR: the containment is the documented
degradation, and a handler that knows better can observe it without changing it.")
  (:report (lambda (condition stream)
             (format stream "agent failure contained at ~(~a~) boundary (turn ~a, step ~a): ~a"
                     (agent-failure-contained-boundary condition)
                     (agent-failure-contained-turn condition)
                     (agent-failure-contained-step condition)
                     (agent-failure-contained-failure condition)))))

;;; ---------------------------------------------------------------------------
;;; Budget exhaustion as a recoverable signal (HN1.2)
;;; ---------------------------------------------------------------------------

(define-condition turn-budget-exhausted (condition)
  ((agent :initarg :agent :initform nil :reader turn-budget-exhausted-agent)
   (turn :initarg :turn :initform nil :reader turn-budget-exhausted-turn)
   (reason :initarg :reason :initform nil :reader turn-budget-exhausted-reason))
  (:documentation
   "A turn's step, wall, token, or cost budget is exhausted.

Signalled inside the RESTART-CASE CONTINUE-TURN establishes, before the turn
ends with REASON (the same `:kind :budget' plist the durable `turn/end' row
carries).  A plain CONDITION: with no handler the signal returns and the turn
ends exactly as it did before this condition existed.  A handler may invoke
CONTINUE-TURN to keep the turn running; the restart's keyword arguments raise
the corresponding dynamic limit for the rest of that turn.")
  (:report (lambda (condition stream)
             (let ((reason (turn-budget-exhausted-reason condition)))
               (format stream "turn ~a exhausted its ~a budget (limit ~a)"
                       (turn-budget-exhausted-turn condition)
                       (getf reason :budget)
                       (getf reason :limit))))))
