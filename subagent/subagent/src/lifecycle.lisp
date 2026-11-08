;;;; lifecycle.lisp --- lifecycle-edge publication for both subagent shapes
;;;;
;;;; Port of `packages/subagent/subagent/src/lifecycle.ts'.
;;;;
;;;; The contained emitter every edge is published through, the one-shot run
;;;; observer, and the continuable Activation observer the continuation manager
;;;; consumes.  Keeping the observer's `start'/`capture'/`settle' ordering out of
;;;; the published surface is deliberate: it is a contract between this file and
;;;; one in-package caller, not something a plugin may depend on.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The emitter is a struct wrapping its function
;;;;     The original's `LifecycleEmitter' is a callable object; a Common Lisp
;;;;     function is not one, so the port keeps a one-slot struct and reaches the
;;;;     closure through LIFECYCLE-EMITTER-EMIT.  `create-lifecycle-emitter'
;;;;     builds it from the service's context and a carrier resolver, the one
;;;;     published constructor.
;;;;   Dispatch goes through the carrier's own context
;;;;     `ctx.events.dispatch('emit', args)' with a carrier is CORDIS's scoped
;;;;     dispatch.  Here the carrier IS a context, so an unscoped edge dispatches
;;;;     through CTX and a scoped one through `(FUNCALL CARRIER PARENT)' — the
;;;;     same filtering, and the same per-listener containment the agent seam's
;;;;     own `agent-dispatch-emit' implements.
;;;;   Only the synchronous throw arm exists
;;;;     The original also attaches a promise rejection handler because a listener
;;;;     may return a promise.  Every listener here is synchronous, so a returned
;;;;     value has nothing to reject and is ignored.
;;;;   A run whose result settled before the observer attached still ends after it
;;;;     `run.result.then(…)' runs its continuation as a microtask, so a producer
;;;;     that answered an already-resolved promise still reports start before end.
;;;;     A completion's listener runs at once on a settled completion instead, so
;;;;     `observe-run' carries that settlement past the start edge and publishes it
;;;;     after, preserving the pair's order.
;;;;   The observer is a struct of the four edge operations
;;;;     `ActivationObserver' is an interface; the port keeps a struct whose four
;;;;     slots are the operations, so the manager reads them by name.
;;;;   `epochStopReason' reads the port's turn-end reason plist
;;;;     `end?.data.reason.kind' is `(GETF (EVENT-DATA END) :REASON)'s `:KIND'.
;;;;   `renderThrown' names a condition by its class
;;;;     A Common Lisp condition has no `name'/'message' pair, so the port reports
;;;;     the class name and the printed condition; an unprintable value falls back
;;;;     to the same fixed sentence.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The contained emitter
;;; ---------------------------------------------------------------------------

(defstruct (lifecycle-emitter (:constructor %make-lifecycle-emitter (fn)))
  "The contained lifecycle emitter one service publishes every edge through.

FN is the closure `(NAME INFO &optional PARENT)' that CORDIS's own event object
would have been in the original."
  (fn nil :read-only t))

(defun make-lifecycle-emitter (fn)
  "Build one contained lifecycle emitter from its edge-publishing FN."
  (%make-lifecycle-emitter fn))

(defun render-thrown (value)
  "Render any listener-thrown VALUE without letting coercion escape containment."
  (handler-case
      (if (typep value 'condition)
          (format nil "~a: ~a" (class-name (class-of value)) (princ-to-string value))
          (princ-to-string value))
    (error () "<unrenderable thrown value>")))

(defun %contained-emit (ctx dispatch-ctx name info)
  "Dispatch NAME carrying INFO through DISPATCH-CTX, containing each listener.

A synchronous throw is logged through CTX's logger without starving a peer
listener, changing the run, or — for provider removal, which fires from a
disposer — breaking teardown."
  (dolist (callback (cordis:events-dispatch
                     (cordis:context-events dispatch-ctx) :emit name (list info)
                     dispatch-ctx))
    (handler-case (funcall callback info)
      (error (condition)
        (cordis:logger-warn
         (cordis:context-logger ctx) "~a"
         (format nil "subagent: ~a listener threw: ~a"
                 (string-downcase (string name)) (render-thrown condition))))))
  (values))

(defun create-lifecycle-emitter (ctx carrier)
  "Build the contained lifecycle emitter this seam publishes every edge through.

CTX is the service's own context, owning the logger; CARRIER resolves the scoped
dispatch carrier for one delegating parent.  Run edges carry that parent, while
provider removal has no parent carrier and reaches listeners unscoped."
  (make-lifecycle-emitter
   (lambda (name info &optional parent)
     (%contained-emit ctx (if parent (funcall carrier parent) ctx) name info))))

(defun lifecycle-emitter-emit (emitter name info &optional parent)
  "Publish NAME carrying INFO through EMITTER, scoped to PARENT when stated."
  (funcall (lifecycle-emitter-fn emitter) name info parent))

;;; ---------------------------------------------------------------------------
;;; One-shot runs
;;; ---------------------------------------------------------------------------

(defun %emit-run-end (emit provider parent run-id id local result error)
  "Publish one run's terminal edge, from whichever settlement arm applies."
  (if error
      (lifecycle-emitter-emit
       emit 'subagent/end
       (list :run-id run-id :provider provider :id id :local local :stop-reason :error)
       parent)
      (let ((output (subagent-result-output result)))
        (lifecycle-emitter-emit
         emit 'subagent/end
         (list* :run-id run-id :provider provider :id id :local local
                :stop-reason (subagent-result-stop-reason result)
                (when (plusp (length output))
                  (list :last-assistant-message output)))
         parent)))
  (values))

(defun observe-run (emit provider parent run)
  "Emit the start/end lifecycle pair for one accepted one-shot RUN.

Answers RUN unchanged.  The terminal observer is attached before the start edge
is dispatched, so no settlement window is missed; a result that had ALREADY
settled when the observer was attached is carried past the start edge and
published after it, which is the ordering the original's promise microtask gave
a producer that answered a settled promise.  Without that carry, a completion
whose continuation runs at once would report the end of a run before its start."
  (let* ((run-id (subagent-run-id (random-uuid)))
         (id (subagent-run-run-id run))
         (local (and (subagent-run-local-agent run) t))
         (identity (list :run-id run-id :provider provider :id id :local local))
         ;; The completion listener runs on the thread that settles the run, which
         ;; can be a worker while this thread is still publishing start; the two
         ;; flags are therefore one critical section rather than two plain
         ;; variables.  A listener that finds STARTED set publishes the end itself,
         ;; and one that does not parks the result for this thread to publish after
         ;; START, so a run whose settlement outran its start still reports both, in
         ;; that order.
         (handshake (eikonal.harness.threads:make-mutex :name "subagent run settlement"))
         (early nil)
         (started nil))
    (job-completion-listen
     (subagent-run-result run)
     (lambda (result error)
       (let ((publish nil))
         (eikonal.harness.threads:with-mutex (handshake)
           (if started
               (setf publish t)
               (setf early (list result error))))
         (when publish
           (%emit-run-end emit provider parent run-id id local result error)))))
    (lifecycle-emitter-emit emit 'subagent/start identity parent)
    (let ((parked nil))
      (eikonal.harness.threads:with-mutex (handshake)
        (setf started t
              parked early))
      (when parked
        (%emit-run-end emit provider parent run-id id local (first parked) (second parked))))
    run))

;;; ---------------------------------------------------------------------------
;;; One Activation's residency epoch
;;; ---------------------------------------------------------------------------

(defstruct (activation-observer (:constructor %make-activation-observer
                                               (&key start capture terminal settle)))
  "The four operations one Activation epoch publishes its edges through."
  (start nil :read-only t)
  (capture nil :read-only t)
  (terminal nil :read-only t)
  (settle nil :read-only t))

(defun epoch-stop-reason (events)
  "Why this child's epoch ended, for the terminal edge and the parent delivery.

EVENTS is this epoch's own event suffix.  The child's own log is authoritative:
teardown succeeding says nothing about whether the model errored, hit its token
ceiling, or was cancelled, so deriving the reason from disposal would report
failed work as completed.  A recorded failure still wins over a cancellation."
  (let* ((work (fold-consumed-work events))
         (end (consumed-work-end work))
         (reason (when end (turn-end-event-reason end)))
         (kind (and reason (getf reason :kind))))
    (cond
      ((eq kind :max-tokens) :max-tokens)
      ((or (eq kind :aborted) (eq kind :interrupted)) :aborted)
      ((eq kind :error) :error)
      ;; A pre-step rejection discarded input this epoch had claimed: the work
      ;; was declined, not done.
      ((eq kind :blocked) :refusal)
      ;; A clean ending and no accounting turn at all share one rule: the epoch
      ;; finished what it was given unless a cancelled queue says otherwise.
      ((or (null kind) (eq kind :completed))
       (if (consumed-work-dropped-unrun work) :aborted :completed))
      (t :error))))

(defun create-activation-observer (emit provider child-id parent)
  "Build the observer for one continuable Activation's residency epoch.

Observers see the same vocabulary as a one-shot run, so a child's start and
settlement stay observable without exposing whether the manager materialized,
woke, or cold-resumed it.  Creation failure before residency emits no edge."
  (let ((identity (list :run-id (subagent-run-id (random-uuid))
                        :provider provider :id child-id :local t))
        ;; A cold resume replays earlier turns, so this epoch's telemetry must
        ;; come from the suffix it actually produced — never the whole session,
        ;; which would report a previous epoch's answer when this one opened no
        ;; turn.
        (boundary 0)
        ;; Assigned by `capture', which the disposal path always runs before
        ;; `settle'; a resident epoch therefore always has its facts by then.
        (captured (list :stop-reason :completed)))
    (labels ((terminal (failure)
               ;; Teardown failure overrides the epoch's own outcome and
               ;; withholds its output: an answer this harness could not durably
               ;; release is not a result.
               (if (null failure) captured (list :stop-reason :error))))
      (%make-activation-observer
       :start (lambda (child)
                (setf boundary (session-next-seq (agent-session child)))
                (lifecycle-emitter-emit emit 'subagent/start identity parent))
       :capture (lambda (child)
                  (let* ((own (session-events (agent-session child) boundary nil :decode nil))
                         (output (final-assistant-output own))
                         (reason (epoch-stop-reason own)))
                    ;; A synchronous teardown can run from inside the child's own
                    ;; turn, before the cancelled turn's aborted end is logged, so
                    ;; the log alone would answer with an earlier clean turn.  A
                    ;; child still in a running turn when it is captured was
                    ;; stopped, not finished.
                    (when (and (eq reason :completed)
                               (eq :running (agent-status child)))
                      (setf reason :aborted))
                    (setf captured (list* :stop-reason reason
                                          (when output (list :output output))))))
       :terminal #'terminal
       :settle (lambda (failure)
                 (let ((facts (terminal failure)))
                   (lifecycle-emitter-emit
                    emit 'subagent/end
                    (list* :run-id (getf identity :run-id)
                           :provider provider :id child-id :local t
                           :stop-reason (getf facts :stop-reason)
                           (when (member :output facts)
                             (list :last-assistant-message (getf facts :output))))
                    parent)))))))
