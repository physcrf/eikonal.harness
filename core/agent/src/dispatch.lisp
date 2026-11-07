;;;; dispatch.lisp --- the fused agent-subject dispatcher
;;;;
;;;; Port of packages/core/agent/src/dispatch.ts.
;;;;
;;;; The dispatcher couples an agent subject to the scope carrier its events route
;;;; through, so the routing key and the payload's `:agent' cannot diverge.  A
;;;; driver that dispatches repeatedly for one agent builds the dispatcher once and
;;;; reuses it, which is what keeps the hot path free of per-call carrier
;;;; construction.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A carrier is a context, so it is built from one
;;;;     Upstream `scopeTarget(agent, agent)' builds a bare receiver object whose
;;;;     symbol-keyed filter Cordis reads off the `thisArg'.  The port's
;;;;     SCOPE-TARGET takes the dispatching context as well, because a Common Lisp
;;;;     context must have a parent: AGENT-CARRIER takes the context the dispatch
;;;;     goes through and extends it with the admission filter.  The registry's
;;;;     entry carrier is built the same way from the registry's own context.
;;;;   There is no `thisArg'
;;;;     The port's event bus reads the filter from the context it is asked to
;;;;     dispatch through, so the carrier IS that context and the callbacks are
;;;;     called with the event arguments alone.  Upstream passes the carrier as
;;;;     the receiver and the callbacks are pre-bound to it.
;;;;   A returned-promise rejection has no counterpart
;;;;     Upstream's emit contains two failure modes per listener — a synchronous
;;;;     throw and a rejected returned promise — because a listener may be async.
;;;;     A Common Lisp listener returns a value, so only the throw is left to
;;;;     contain, and the `Promise.resolve(...).catch(...)' half goes.
;;;;   The waterfall's inner continuation is a thunk
;;;;     `context-waterfall' calls the innermost behaviour with the listener
;;;;     arguments followed by the continuation, so the port wraps the caller's
;;;;     zero-argument thunk to absorb them.  A caller therefore passes the same
;;;;     shape upstream's `...rest' ends with.

(in-package #:eikonal.harness.core.agent)

;;; ---------------------------------------------------------------------------
;;; The dispatcher
;;; ---------------------------------------------------------------------------

(defstruct (agent-event-dispatch (:constructor %make-agent-event-dispatch (agent carrier)))
  "One agent's fused dispatcher: the subject and the carrier it routes through.

CARRIER is the context whose admission filter decides which listeners hear the
event, and AGENT is the subject injected into every payload — the same value the
carrier is keyed by, which is what makes the two impossible to diverge."
  (agent nil)
  (carrier nil))

(defun agent-carrier (ctx agent)
  "Build the scope carrier an agent's events are dispatched through.

CTX is the dispatching context and the parent of the carrier.  The carrier
admits a listener tagged with the agent itself or with any ancestor of it, so an
event flows up the scope chain and never down, and a listener registered in the
agent's own scope hears only that agent."
  (scope-target ctx agent agent))

(defun agent-events (ctx agent &optional carrier)
  "Build a dispatcher that couples AGENT to its scope carrier.

CTX is the context to dispatch through, which may be any context of the app: the
carrier decides the filtering, not CTX.  CARRIER defaults to one built for AGENT;
a caller that dispatches repeatedly passes the one its driver built once."
  (%make-agent-event-dispatch agent (or carrier (agent-carrier ctx agent))))

(defun %fused-payload (dispatch payload)
  "PAYLOAD with the dispatcher's subject injected, as the payload listeners see.

The injection comes first and any `:agent' the caller stated is dropped, so a
structurally acceptable payload that happens to carry one cannot override the
subject the dispatcher owns."
  (cons :agent
        (cons (agent-event-dispatch-agent dispatch)
              (loop for (key value) on payload by #'cddr
                    unless (eq key :agent)
                      append (list key value)))))

;;; ---------------------------------------------------------------------------
;;; The three dispatch modes
;;; ---------------------------------------------------------------------------

(defun agent-dispatch-emit (dispatch name payload)
  "Fire-and-forget notification of NAME in the agent's scope.

Every listener is invoked, and a throw is logged and contained per listener, so a
notification cannot veto lifecycle progress or starve a later observer.  The
listener snapshot is resolved here rather than through `context-emit', because
that function stops at the first throwing listener."
  (let* ((carrier (agent-event-dispatch-carrier dispatch))
         (fused (%fused-payload dispatch payload))
         (callbacks (cordis::events-dispatch (cordis:context-events carrier)
                                             :emit name (list fused) carrier)))
    (dolist (callback callbacks)
      (handler-case (funcall callback fused)
        (error (condition)
          (cordis:logger-warn
           (cordis:context-logger carrier) "~a"
           (format nil "agent event ~s listener threw: ~a"
                   (string-downcase (string name))
                   (princ-to-string condition))))))
    nil))

(defun agent-dispatch-serial (dispatch name payload)
  "Awaited in-order dispatch of NAME in the agent's scope.

Answers the serial chain's result: the first listener's bail value, or NIL when
no listener bailed.  A listener failure propagates and stops the chain, which is
the contract a creation announcement relies on.

A listener that returns any non-NIL value BAILS the chain and starves the ones
behind it — the original's `value !== null && value !== false && value !==
undefined'.  An observer that only records something must therefore end with NIL,
which is this port's spelling of the original's `void lifecycle.push(...)'."
  (cordis:context-serial (agent-event-dispatch-carrier dispatch)
                         name (%fused-payload dispatch payload)))

(defun agent-dispatch-waterfall (dispatch name payload next)
  "Around-middleware dispatch of NAME in the agent's scope.

NEXT is the innermost behaviour, called with no arguments and answering the
default value the listener chain wraps; a listener that returns without calling
its own `next' vetoes the rest of the chain.  Answers the composed result."
  (cordis:context-waterfall
   (agent-event-dispatch-carrier dispatch)
   name
   (%fused-payload dispatch payload)
   (lambda (&rest ignored)
     (declare (ignore ignored))
     (funcall next))))

(defun emit-agent-event (ctx agent name payload)
  "Emit one contained agent notification without allocating a retained dispatcher."
  (agent-dispatch-emit (agent-events ctx agent) name payload))

;;; ---------------------------------------------------------------------------
;;; Prompt assembly
;;; ---------------------------------------------------------------------------

(defun assemble-context-for (agent &optional signal turn step
                                   &key tool-set model-selection)
  "Build the prompt assembly context with agent and scope set together.

The two are set here rather than by each caller, so an agent-scoped prompt or
tool contribution cannot be silently omitted by passing one without the other.
SIGNAL, TURN, and STEP are stated only when the assembly belongs to a step of a
turn.  A prompt section that wants to vary by turn (\"first turn\", \"before the
first tool call\") can read `:turn' / `:step' instead of walking the session log
to infer them."
  (list* :agent agent :scope agent
         (append (when signal (list :signal signal))
                 (when turn (list :turn turn))
                 (when step (list :step step))
                 (when tool-set (list :tool-set tool-set))
                 (when model-selection (list :model-selection model-selection)))))
