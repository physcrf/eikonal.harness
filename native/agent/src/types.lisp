;;;; types.lisp --- the live agent interface and the agent event vocabulary
;;;;
;;;; Port of packages/core/agent/src/types.ts and src/runtime-types.ts.  The
;;;; interfaces, their accessors, and their generic functions are authored here:
;;;; a backend in another package
;;;; (EIKONAL.HARNESS.NATIVE.AGENT-LOOP) subclasses AGENT and INBOX and
;;;; implements the same generic functions, and a native consumer reaches those
;;;; methods through this package.
;;;;
;;;; Upstream those two files are the public agent vocabulary: an `Agent'
;;;; interface that `runtime-types.ts' augments with the live runtime face, the
;;;; `Inbox' interface a driver implements, the value shapes the driver and its
;;;; listeners exchange, and one `declare module' block per event the agent
;;;; family dispatches.  A TypeScript interface has no runtime presence, so what
;;;; survives here is the vocabulary: the two interfaces a backend implements
;;;; become abstract classes, and every value shape is a plist whose keys are
;;;; written out below.
;;;;
;;;; Why the interfaces are classes.  `Agent' and `Inbox' are implemented by
;;;; `dsh-agent-loop', which is a separate package, and a Common Lisp port has no
;;;; compile-time obligation to implement an interface.  An abstract class whose
;;;; methods signal is what a backend subclasses, and a forgotten method fails at
;;;; the call rather than at compile time — the same shape
;;;; EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS, EIKONAL.HARNESS.SPILL.SPILL, and
;;;; EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE take.
;;;;
;;;; The value shapes, with the keys this port spells them with:
;;;;
;;;;   agent options    (:provider "p" :model "m" [:reasoning-effort "high"]
;;;;                     [:max-tokens 8192])
;;;;                    The reasoning effort is the adapter-owned string the
;;;;                    original brands; a brand is an identity cast and is not
;;;;                    ported, so it stays the string.
;;;;   cancel options   (:keep-inbox t) — the key is stated only when the caller
;;;;                    wants queued work preserved.
;;;;   pre-step decision  (:kind :reject) or (:kind :enter :messages #(…)
;;;;                    [:starts-request-series t])
;;;;   request error action  (:kind :retry) or NIL for "the failure is terminal"
;;;;   inbox state      (:next-turn #(…) :next-step #(…)), the complete pending
;;;;                    value reconstructed from durable splices.  The wire form
;;;;                    is the same two keys holding JSON values, which is what
;;;;                    the projection table keeps for a Remote boundary.
;;;;   turn boundaries  (:open-turn-start-seq N :last-step-start-seq N
;;;;                    :last-step-boundary (:kind :start|:end :seq N) :last-turn N)
;;;;                    — the fold `dsh-agent-loop' registers under the
;;;;                    projection key `turnBoundary'.  A reader treats an absent
;;;;                    key as capability absence, not a corrupt state.
;;;;   stream frame     (:type :start|:chunk|:end …) — one process-local assistant
;;;;                    streaming publication.  `:start' carries `:attempt-id',
;;;;                    `:revision', `:turn', and `:step'; `:chunk' carries
;;;;                    `:attempt-id', `:revision', a dense zero-based `:index',
;;;;                    `:time', and the `:chunk' itself; `:end' carries
;;;;                    `:attempt-id', `:revision', the `:index' one past the last
;;;;                    emitted frame, and an `:outcome' of
;;;;                    `(:kind :committed :event-type :assistant/message|
;;;;                    :assistant/attempt :seq N)' or `(:kind :abandoned)'.
;;;;
;;;; The event vocabulary.  Upstream declares it with `declare module'; here it
;;;; is a symbol a context is dispatched through, so what this file can do is
;;;; name each event, its payload, and its mode.  Every payload carries the
;;;; subject agent as `:agent', injected by the fused dispatcher rather than by
;;;; the caller (see DISPATCH.LISP), and every dispatch is scope-filtered:
;;;; listeners registered in the agent's scope hear it and a sibling's do not.
;;;;
;;;;   agent/created             serial     (:agent :source [:signal]) — awaited
;;;;                                        in order before creation resolves
;;;;   agent/disposed            emit       (:agent)
;;;;   agent/status              emit       (:agent :status :idle|:running)
;;;;   agent/inbox/inserted      emit       (:agent :message)
;;;;   agent/inbox/claimed       emit       (:agent :message :turn)
;;;;   agent/inbox/discarded     emit       (:agent :message)
;;;;   agent/turn-start          serial     (:agent :turn :signal) — live boundary
;;;;   agent/turn-end            serial     (:agent :turn :reason) — live boundary
;;;;   agent/pre-step            waterfall  (:agent :messages :turn :step :signal)
;;;;                                        → a pre-step decision
;;;;   agent/request             waterfall  (:agent :turn :step :signal)
;;;;                                        → the call configuration
;;;;   agent/request-error       waterfall  (:agent :turn :step :provider :failure
;;;;                                        :retry-policy :signal)
;;;;                                        → a request error action
;;;;   agent/assistant-stream    emit       (:agent :frame)
;;;;   agent/turn-stopping       serial     (:agent :turn :signal)
;;;;   agent/error               emit       (:agent :turn :step :error)

(in-package #:eikonal.harness.native.agent)

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object)) :operation operation))

;;; ---------------------------------------------------------------------------
;;; One live agent
;;; ---------------------------------------------------------------------------

(defclass agent ()
  ((id :initarg :id :reader agent-id)
   (options :initarg :options :initform '() :reader agent-options)
   (session :initarg :session :reader agent-session)
   (inbox :initarg :inbox :reader agent-inbox)
   (status :initarg :status :initform :idle :accessor agent-status)
   (ctx :initarg :ctx :reader agent-ctx))
  (:documentation
   "One live agent, as its driver and its listeners see it.

ID is the shared agent and session identity, and SESSION is the live session
whose log is the durable source of truth.  OPTIONS is the provider route and
model this agent's requests use; INBOX is its access to durable pending work;
STATUS is the lifecycle state mirrored on every `agent/status' transition; and
CTX is the agent-scoped context, whose contributions are agent-local and unwind
on disposal.

The registry reads ID and SESSION and nothing else: identity is what it stores
and what it checks against the session.  Everything else is the driver's, which
is why a stub with those two members satisfies this package's own cases."))

(defgeneric agent-cancel (agent cause &optional options)
  (:documentation
   "Clear queued and steering work — unless OPTIONS keeps it — and abort the
active turn or between-turn task.

CAUSE is the stable caller intent carried by the active operation signal, and
the FIRST cause wins for that activity.  With no active activity, cancellation is
a no-op and does not arm later work.")
  (:method ((agent agent) cause &optional options)
    (declare (ignore cause options))
    (%unimplemented agent 'agent-cancel)))

(defgeneric agent-when-idle (agent)
  (:documentation
   "Resolve after the current whole-agent activity reaches quiescence.

This follows replacement work started before the observed driver retires, but
does not identify the settlement of any particular message.  A synchronous port
answers whether no active driver or maintenance task remains and no command is
still queued for the agent's own thread.")
  (:method ((agent agent))
    (%unimplemented agent 'agent-when-idle)))

(defgeneric agent-run-maintenance (agent task)
  (:documentation
   "Run one non-turn maintenance TASK from the true idle phase.

TASK takes an abort signal, which AGENT-CANCEL aborts.  The task starts
synchronously after claiming that phase; later waking input remains in the inbox
until the task settles, while public status stays `idle'.  Signals synchronously
when turn-driving or another maintenance task already owns the agent.")
  (:method ((agent agent) task)
    (declare (ignore task))
    (%unimplemented agent 'agent-run-maintenance)))

(defgeneric agent-send (agent message target wakeup)
  (:documentation
   "Route identified MESSAGE to an inbox boundary and optionally wake the driver.

TARGET is `:next-turn' or `:next-step' and WAKEUP says whether delivery may wake
the driver.  Waking input submitted after active cancellation is queued for the
next turn and runs when the aborted activity converges to idle; a `disposed'
cancel leaves it parked.")
  (:method ((agent agent) message target wakeup)
    (declare (ignore message target wakeup))
    (%unimplemented agent 'agent-send)))

(defgeneric agent-followup (agent message)
  (:documentation
   "Queue an ordinary follow-up turn and wake the driver.

The item becomes the sole ordinary message of its own turn.")
  (:method ((agent agent) message)
    (declare (ignore message))
    (%unimplemented agent 'agent-followup)))

(defgeneric agent-steer (agent message)
  (:documentation
   "Submit steering for the nearest step.

An idle driver starts a turn; a running driver consumes it at its next step
boundary.  A rejected step leaves steering parked in the inbox until the next
wake, and cancellation or disposal may discard pending steering.")
  (:method ((agent agent) message)
    (declare (ignore message))
    (%unimplemented agent 'agent-steer)))

(defgeneric agent-inject (agent message)
  (:documentation
   "Queue model-facing context for the next pre-step without waking the driver.

A running driver claims it at the nearest later step boundary; an idle driver
leaves it pending until follow-up or steering wakes it.  It may miss a request
whose pre-step already claimed its batch, and cancellation or disposal may
discard it.")
  (:method ((agent agent) message)
    (declare (ignore message))
    (%unimplemented agent 'agent-inject)))

(defun make-agent-options (&key provider model reasoning-effort max-tokens)
  "Build one agent's provider route and model.

Every member is optional: an absent PROVIDER or MODEL leaves the route to the
adapter's default, and an absent REASONING-EFFORT restores the selected model's
provider default rather than inheriting a previous choice."
  (append (when provider (list :provider provider))
          (when model (list :model model))
          (when reasoning-effort (list :reasoning-effort reasoning-effort))
          (when max-tokens (list :max-tokens max-tokens))))

(defun agent-options-provider (options)
  "The provider route OPTIONS names, or NIL for the adapter's default."
  (getf options :provider))

(defun agent-options-model (options)
  "The model id OPTIONS names, or NIL for the adapter's default."
  (getf options :model))

(defun agent-options-reasoning-effort (options)
  "The adapter-owned reasoning effort OPTIONS names, or NIL for provider default."
  (getf options :reasoning-effort))

(defun agent-options-max-tokens (options)
  "The maximum output tokens per request OPTIONS names, or NIL for the default."
  (getf options :max-tokens))

;;; ---------------------------------------------------------------------------
;;; One agent's pending work
;;; ---------------------------------------------------------------------------

(defclass inbox ()
  ((next-turn :initarg :next-turn :initform '() :reader inbox-next-turn)
   (next-step :initarg :next-step :initform '() :reader inbox-next-step))
  (:documentation
   "Agent-owned access to durable pending work; concrete storage belongs to the driver.

NEXT-TURN holds prompts awaiting individual turns and NEXT-STEP holds input
awaiting the next step boundary.  Every mutation is durably recorded before it is
observable, which is what makes a cancellation readable after the fact: the
`spliced' record is the only account of input a cancellation took before any turn
could open over it.

The two lists are the reconstructed value, not a live view: a reader that needs
the current state reads the agent's session log through the projection registry."))

(defgeneric inbox-clear (inbox)
  (:documentation
   "Durably cancel all pending input, clearing next-step before next-turn.")
  (:method ((inbox inbox))
    (%unimplemented inbox 'inbox-clear)))

(defgeneric inbox-append (inbox target message)
  (:documentation "Append MESSAGE to the pending list TARGET names.")
  (:method ((inbox inbox) target message)
    (declare (ignore target message))
    (%unimplemented inbox 'inbox-append)))

(defgeneric inbox-prepend (inbox target message)
  (:documentation "Prepend MESSAGE to the pending list TARGET names.")
  (:method ((inbox inbox) target message)
    (declare (ignore target message))
    (%unimplemented inbox 'inbox-prepend)))

(defgeneric inbox-replace (inbox message-id new-message)
  (:documentation
   "Replace one pending message in place, answering whether it was still pending.")
  (:method ((inbox inbox) message-id new-message)
    (declare (ignore message-id new-message))
    (%unimplemented inbox 'inbox-replace)))

(defgeneric inbox-remove (inbox message-id)
  (:documentation
   "Remove one pending message, answering whether it was still pending.")
  (:method ((inbox inbox) message-id)
    (declare (ignore message-id))
    (%unimplemented inbox 'inbox-remove)))

(defgeneric inbox-splice (inbox target start delete-count inserted)
  (:documentation
   "Apply standard splice semantics and durably record the normalized result.

START is the splice position, DELETE-COUNT the maximum number of messages to
remove, and INSERTED the messages to insert at the resolved position.  The answer
is the messages the splice removed.")
  (:method ((inbox inbox) target start delete-count inserted)
    (declare (ignore target start delete-count inserted))
    (%unimplemented inbox 'inbox-splice)))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------

(defmethod print-object ((agent agent) stream)
  "Print AGENT as its id, status, and session, without walking the inbox."
  (print-unreadable-object (agent stream :type t :identity t)
    (format stream "~a ~(~a~) session=~a"
            (agent-id agent)
            (agent-status agent)
            (agent-session agent))))

(defmethod describe-object ((agent agent) stream)
  "Describe AGENT's identity, route, and session for the REPL."
  (format stream "~&~a~%  id: ~a~%  status: ~(~a~)~%  provider: ~a~%  model: ~a~%  session: ~a~%"
          agent
          (agent-id agent)
          (agent-status agent)
          (or (agent-options-provider (agent-options agent)) "(none)")
          (or (agent-options-model (agent-options agent)) "(none)")
          (agent-session agent)))
