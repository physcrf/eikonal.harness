;;;; engine.lisp --- the workflow engine's events and run lifecycle
;;;;
;;;; Port of the lifecycle contract in `packages/workflow/workflow/src/index.ts': a run's
;;;; result never rejects (a failed script settles as a status plus text), `workflow/end'
;;;; fires exactly once as the result settles, a listener's own failure is contained rather
;;;; than breaking the emitting caller, and disposal stops further events.
;;;;
;;;; Differences from the original:
;;;;   The engine is a struct with listeners
;;;;     The original is an abstract Cordis service and emits through `ctx.emit'.  The
;;;;     discipline it documents — contained listeners, exactly-one end event, a result that
;;;;     does not reject — is what this file states.
;;;;   A settled run carries status and error text
;;;;     `(:status :completed|:failed|:cancelled :value … :error TEXT)' is the port's answer to
;;;;     the original's promise that resolves with either outcome.

(in-package #:eikonal.harness.workflow.workflow)

(defparameter +workflow-event-names+
  '("workflow/start" "workflow/phase" "workflow/log"
    "workflow/agent-start" "workflow/agent-end" "workflow/end")
  "Every event a workflow engine emits.")

(defstruct (workflow-engine (:constructor make-workflow-engine))
  "The engine's listeners and disposal state."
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

(defstruct (workflow-run (:constructor make-workflow-run (&key id)))
  "One run's identity and settled outcome."
  (id nil)
  (status :running)
  (value nil)
  (error nil))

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
