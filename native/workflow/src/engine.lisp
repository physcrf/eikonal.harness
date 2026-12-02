;;;; engine.lisp --- the workflow engine's events and run lifecycle
;;;;
;;;; Port of the lifecycle contract in `packages/workflow/workflow/src/index.ts':
;;;; a run's result never rejects (a failed script settles as a status plus text),
;;;; `workflow/end' fires exactly once as the result settles, a listener's own
;;;; failure is contained rather than breaking the emitting caller, and disposal
;;;; stops further events.
;;;;
;;;; Differences from the original:
;;;;   The standalone engine is a struct with listeners
;;;;     The original is an abstract Cordis service and emits through `ctx.emit'.
;;;;     The discipline it documents — contained listeners, exactly-one end event,
;;;;     a result that does not reject — is what this file states.  WORKFLOW-ON and
;;;;     WORKFLOW-EMIT are the bus a caller may drive without a composition.
;;;;   A settled run carries status and error text
;;;;     `(:status :completed|:failed|:cancelled :value … :error TEXT)' is the
;;;;     port's answer to the original's promise that resolves with either outcome.
;;;;   The engine base is a plain native service
;;;;     WORKFLOW-ENGINE-BASE is a DEFINE-SERVICE class, not a framework service.
;;;;     It owns the disposer stack ACTIVATE resets and DEACTIVATE runs in reverse;
;;;;     an implementation subclasses it and implements WORKFLOW-ENGINE-START.
;;;;   Event delivery is an injected capability
;;;;     The source dispatched `workflow/*' through the engine's Cordis context
;;;;     (`ctx.emit').  The native seam has no context, so the base class takes an
;;;;     EMITTER function `(NAME &REST ARGUMENTS)' as a constructor argument and a
;;;;     WARN sink for a listener failure.  The composition supplies both; a
;;;;     programmatic engine with no emitter simply emits nothing.  That is the
;;;;     same containment the source documented, with the delivery mechanism
;;;;     moved to the caller that owns the listeners.

(in-package #:eikonal.harness.native.workflow)

(alexandria:define-constant +workflow-event-names+ '("workflow/start" "workflow/phase" "workflow/log"
    "workflow/agent-start" "workflow/agent-end" "workflow/end")
  :test #'equalp
  :documentation "Every event a workflow engine emits.")

;;; ---------------------------------------------------------------------------
;;; The standalone event bus
;;; ---------------------------------------------------------------------------

(defstruct (workflow-engine (:constructor make-workflow-engine))
  "The standalone engine's listeners and disposal state."
  (listeners '())
  (disposed-p nil)
  (contained-failures '()))

(defun workflow-on (engine event-name listener)
  "Register LISTENER for EVENT-NAME, answering a disposer.

An unknown event name is refused: a listener that can never fire would look like a broken
engine rather than a typo."
  (unless (member event-name +workflow-event-names+ :test #'equal)
    (error "~s is not a workflow event" event-name))
  (setf (workflow-engine-listeners engine)
        (append (workflow-engine-listeners engine) (list (cons event-name listener))))
  (lambda ()
    (setf (workflow-engine-listeners engine)
          (remove (cons event-name listener) (workflow-engine-listeners engine)
                  :test #'equal))
    nil))

(defun workflow-emit (engine event-name &rest arguments)
  "Emit EVENT-NAME with ARGUMENTS, containing every listener failure.

A listener that signals is recorded and skipped: the script must not die because a progress
sink did, and the failure stays visible in `CONTAINED-FAILURES'."
  (when (workflow-engine-disposed-p engine)
    (return-from workflow-emit nil))
  (dolist (entry (workflow-engine-listeners engine))
    (when (equal (car entry) event-name)
      (handler-case (apply (cdr entry) arguments)
        (error (condition)
          (setf (workflow-engine-contained-failures engine)
                (append (workflow-engine-contained-failures engine)
                        (list (cons event-name condition))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; One run
;;; ---------------------------------------------------------------------------

(defstruct (workflow-run (:constructor make-workflow-run (&key id meta)))
  "One run's identity and settled outcome."
  (id nil)
  (meta nil)
  (status :running)
  (value nil)
  (error nil)
  (agents-started 0))

;;; ---------------------------------------------------------------------------
;;; The abstract engine
;;; ---------------------------------------------------------------------------

(define-service workflow-engine-base
    (:documentation
     "The abstract engine an implementation subclasses.

An engine implementation starts a run and publishes the six `workflow/*' events;
observers see the lifecycle, never the run control.  The abstract class carries
the event discipline (contained listeners, one end event per run) so every
implementation shares it, which is the original's abstract `WorkflowEngine'
service.

EMITTER is the `workflow/*' delivery capability, a function of
`(NAME &REST ARGUMENTS)'; WARN is the sink a contained listener failure reports
through, a function of `(CONTROL &REST ARGUMENTS)'.  Both are constructor
arguments because the native seam owns no context.  The class says BASE because
the `workflow-engine' service key belongs to the composition's provide, not to
this package.")
  ((disposers :initform '() :accessor workflow-engine-base-disposers)
   (emitter :initarg :emitter :initform nil :reader workflow-engine-emitter)
   (warn :initarg :warn :initform nil :reader workflow-engine-warn)))

(defmethod activate ((engine workflow-engine-base))
  "Start ENGINE and reset its disposer list.

The abstract seam registers nothing of its own, so the list starts empty.  An
implementation that subscribes to something pushes each disposer here and
DEACTIVATE runs them reversed, which makes a partial ACTIVATE safe to roll back."
  (setf (workflow-engine-base-disposers engine) '())
  engine)

(defmethod deactivate ((engine workflow-engine-base))
  "Run every disposer ENGINE owns, in reverse registration order."
  (dolist (dispose (reverse (workflow-engine-base-disposers engine)))
    (funcall dispose))
  (setf (workflow-engine-base-disposers engine) '())
  (values))

(defgeneric workflow-engine-start (engine request)
  (:documentation
   "Validate REQUEST and execute it, answering a settled WORKFLOW-RUN.

REQUEST is `(:meta META :plan PLAN :args JSON :parent AGENT [:signal SIGNAL])'.
Invalid requests signal WORKFLOW-ERROR before any child is started; a live run's
failure settles the run instead of signalling out of the caller's execution path.")
  (:method ((engine workflow-engine-base) request)
    (declare (ignore request))
    (error "this workflow engine does not implement start")))

(defun workflow-emit-event (engine name &rest arguments)
  "Emit a `workflow/*' event NAME with ARGUMENTS through ENGINE's EMITTER.

Every listener runs, and the whole dispatch is contained: a progress sink that
fails must not take the script down with it.  The failure is reported through the
engine's WARN sink when one was supplied, because the composition — not this
engine — owns the listener set."
  (let ((emitter (workflow-engine-emitter engine)))
    (when emitter
      (handler-case
          (apply emitter name arguments)
        (error (condition)
          (let ((warn (workflow-engine-warn engine)))
            (when warn
              (ignore-errors
                (funcall warn "workflow: ~a listener failed: ~a" name condition))))))))
  nil)

(defun workflow-settle (engine run &key status value error)
  "Settle RUN with STATUS, VALUE, and ERROR, emitting `workflow/end' exactly once.

The caller does not choose whether the end event fires: settling is what fires it, and a
second settle answers NIL without emitting — the original's guarantee that the terminal event
arrives once, whatever order the script, its children, and disposal finish in."
  (when (eq (workflow-run-status run) :running)
    (setf (workflow-run-status run) status
          (workflow-run-value run) value
          (workflow-run-error run) error)
    (workflow-emit engine "workflow/end" run)
    t))

(defun workflow-engine-dispose (engine)
  "Dispose ENGINE: no further event is emitted.

The original's disposal also waits for the script and its children; that wait belongs to the
composition, so what is stated here is the observable rule — a disposed engine stays silent."
  (setf (workflow-engine-disposed-p engine) t)
  nil)
