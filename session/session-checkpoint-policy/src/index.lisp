;;;; index.lisp --- semantic durability checkpoints at three boundaries
;;;;
;;;; Port of packages/session/session-checkpoint-policy/src/index.ts.
;;;;
;;;; Three listeners make "committed" mean "durable" at the points where a
;;;; process could otherwise lose work:
;;;;
;;;;   llm/stream      the complete logged request prefix is made durable before
;;;;                   the adapter is constructed or asked for a first chunk, so
;;;;                   a checkpoint rejection prevents adapter dispatch.
;;;;   tools/execute   a top-level tool call's recorded call is made durable
;;;;                   before the tool body runs.  A nested dispatch reuses the
;;;;                   outer call's checkpoint and does not flush again, and a
;;;;                   call cancelled while the checkpoint was in flight answers
;;;;                   the canonical aborted-before-dispatch result.
;;;;   agent/pre-step  everything committed by the preceding step is persisted
;;;;                   before the next request; the first step's call is a no-op
;;;;                   beyond any prompt intake.
;;;;
;;;; Every checkpoint is fail-closed: a flush that signals means the downstream
;;;; side effect is never invoked.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The checkpoint is the session store's, not a persistence method
;;;;     `ctx.sessions.flush(session)' checks the live session store, whose
;;;;     `session/flush' listeners are what a backend drains on.  The port owns
;;;;     that spelling in SESSION-STORE-FLUSH, so the policy resolves the store
;;;;     once and flushes through it; the injected persistence seam is only the
;;;;     activation condition the original's inject list also states.
;;;;
;;;;   There is no asynchrony
;;;;     Both the wrapper's `await ctx.sessions.flush(...)' and the deferred
;;;;     generator it returns exist to interleave with a promise.  Every call
;;;;     here is synchronous, so each listener is the plain body: flush, then
;;;;     delegate, in one stack frame.
;;;;
;;;;   An absent request identity is an absent key
;;;;     `options.sessionId === undefined' is `(NULL (GETF OPTIONS :SESSION-ID))'
;;;;     — the loop-built request carries `:session-id' only for a session it
;;;;     owns, and a session id is never NIL.
;;;;
;;;;   The Loader namespace guard has no counterpart
;;;;     The original also proves the module keeps its namespace when a default
;;;;     export is unwrapped.  A DEFPLUGIN registers its metadata on the name
;;;;     symbol instead, so the same facts are read from the plugin spec; see the
;;;;     test suite.

(in-package #:eikonal.harness.session.session-checkpoint-policy)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +session-checkpoint-policy-name+ 'session-checkpoint-policy
  "The Cordis plugin name, for Loader diagnostics and the plugin spec.")

(defconstant +llm-service-name+ 'llm
  "The LLM service this policy's request boundary wraps.

EIKONAL.HARNESS.LLM.LLM exports the service name symbol but no constant for it, so the symbol
is imported and given a local name here.  It has to be that very symbol: a context
resolves a service by the symbol it was provided under, and two packages spelling
`llm' intern two different symbols.")

(alexandria:define-constant +session-checkpoint-policy-inject+ (list +llm-service-name+
        +session-persistence-service-name+
        +sessions-service-name+
        +tool-runtime-service-name+)
  :test #'equalp
  :documentation "The services whose presence gates activation, in the original's own order.

The four are not all used: the persistence seam is named so the policy only
activates where durability is deployed, and the store is the one every checkpoint
actually flushes through.")

;;; ---------------------------------------------------------------------------
;;; The three checkpoints
;;; ---------------------------------------------------------------------------

(define-condition checkpoint-failed (condition)
  ((cause :initarg :cause :reader checkpoint-failed-cause))
  (:documentation
   "One durable checkpoint flush failed; RETRY-CHECKPOINT is available to a handler.

SIGNALLED from inside %FLUSH-CHECKPOINT's restart-case, before the original CAUSE
is re-signalled.  The base wrapper retries once, because a transient durability
failure should not abort a turn; a second failure propagates exactly as before.")
  (:report (lambda (condition stream)
             (format stream "durable checkpoint failed: ~a"
                     (checkpoint-failed-cause condition)))))

(defun %flush-checkpoint (store session &optional (state (list nil)))
  "Flush SESSION through STORE, offering RETRY-CHECKPOINT and retrying once.

STATE is a one-element mutable list shared with the retry, so the outer
HANDLER-BIND sees that the budget is spent and does not retry again when the
retry's own condition unwinds back through it."
  (handler-bind
      ((checkpoint-failed
         (lambda (condition)
           (declare (ignore condition))
           (unless (car state)
             (setf (car state) t)
             (invoke-restart 'retry-checkpoint)))))
    (restart-case
        (handler-case (session-store-flush store session)
          (error (condition)
            (signal 'checkpoint-failed :cause condition)
            (error condition)))
      (retry-checkpoint ()
        :report "Retry the checkpoint flush once."
        (%flush-checkpoint store session state))
      (skip-checkpoint ()
        :report "Continue without completing this checkpoint."
        nil))))

(defun %checkpoint-model-request (store options next)
  "Make the request's logged prefix durable, then construct the downstream stream.

An absent or already-detached session id delegates untouched: neither names a live
session to flush."
  (let ((id (getf options :session-id)))
    (if (null id)
        (funcall next)
        (let ((session (session-store-get store id)))
          (if (null session)
              (funcall next)
              (progn (%flush-checkpoint store session)
                     (funcall next)))))))

(defun %checkpoint-tool-dispatch (store exec next)
  "Make a top-level call's recorded dispatch durable, then run the tool body.

A call with no agent, or one whose parent is stated, is a nested dispatch that
reuses its outer call's checkpoint and delegates immediately.  A call cancelled
while the checkpoint was in flight answers the canonical aborted-before-dispatch
result instead of running its body."
  (let ((agent (execution-agent exec)))
    (if (or (null agent) (execution-parent exec))
        (funcall next)
        (progn
          (%flush-checkpoint store (agent-session agent))
          (if (abort-signal-aborted-p (execution-signal exec))
              (tool-aborted-before-dispatch-result)
              (funcall next))))))

(defun %checkpoint-pre-step (store payload next)
  "Persist everything the preceding step committed, then continue pre-step.

The first step has nothing behind it beyond any prompt intake, so the flush is an
intentional no-op there."
  (%flush-checkpoint store (agent-session (getf payload :agent)))
  (funcall next))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun apply-session-checkpoint-policy (ctx)
  "Install the three checkpoint listeners as effects on CTX and answer NIL.

The store is resolved once, at install time, so a checkpoint is a plain call; the
listeners are effects of the plugin's own fiber, which is what disposal unwinds."
  (let ((store (cordis:context-get ctx +sessions-service-name+)))
    (cordis:context-on ctx 'llm/stream
                       (lambda (options next)
                         (%checkpoint-model-request store options next)))
    (cordis:context-on ctx 'tools/execute
                       (lambda (exec next)
                         (%checkpoint-tool-dispatch store exec next)))
    (cordis:context-on ctx 'agent/pre-step
                       (lambda (payload next)
                         (%checkpoint-pre-step store payload next))))
  nil)

(cordis:defplugin-class session-checkpoint-policy () ()
  :inject +session-checkpoint-policy-inject+)

(defmethod cordis:activate ((plugin session-checkpoint-policy) scope)
  "Register the semantic durability checkpoints for requests, tool dispatch, and steps.

The inject list makes activation conditional on the model runtime, the persistence
seam, the session store, and the tool registry together: durability is only
meaningful where all four are deployed.  The boundaries and their fail-closed
behavior are the policy."
  (declare (ignore scope))
  (apply-session-checkpoint-policy (cordis:lifecycle-plugin-ctx plugin)))
