;;;; engine.lisp --- the mountable workflow engine that executes a plan
;;;;
;;;; Port of `packages/workflow/workflow-ptc/src/index.ts' as this port can
;;;; honestly carry it: the agent options bag, the default label, the child-output
;;;; text, the two caps, the fatality rule the combinators branch on — and, in
;;;; place of the JavaScript VM realm, a PLAN INTERPRETER that executes the same
;;;; orchestration expressed as JSON data (agent, parallel, pipeline, phase, log).
;;;;
;;;; Differences from the original:
;;;;   The run settles synchronously
;;;;     `start' returns a settled run rather than a live handle whose promise
;;;;     resolves later.  The port has no event loop; the caller that started the
;;;;     run is the caller that awaits it, so the answer is already final and
;;;;     `dispose' has nothing left to wait for.
;;;;   The child runner is a slot
;;;;     The original starts children through `ctx.subagents' inside the PTC host.
;;;;     Here the runner is a function a deployment may replace (tests do),
;;;;     defaulting to the subagent runtime injected as SUBAGENTS; the engine's
;;;;     caps and event discipline are independent of it.
;;;;   The service is a plain native class
;;;;     upstream's `defservice workflow-ptc (workflow-engine-base)' with `:config'
;;;;     and `:provide' becomes WORKFLOW-PTC, a plain subclass of the native
;;;;     WORKFLOW-ENGINE-BASE.  Its row configuration, subagent runtime, event
;;;;     emitter, and warning sink are constructor arguments; ACTIVATE resolves
;;;;     the configuration and DEACTIVATE runs the inherited disposer stack in
;;;;     reverse.  No body calls a context lookup.

(in-package #:eikonal.harness.native.workflow-ptc)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;;;

(defun %min-one-number-p (value)
  "Whether VALUE is a number at or above one."
  (and (numberp value) (>= value 1)))

(deftype min-one-number ()
  '(satisfies %min-one-number-p))

(defconfig workflow-ptc-config
  ((provider
    :type :string :default "spawn"
    :documentation "The child provider the default runner starts through.")
   (max-total-agents
    :type min-one-number :default 1000
    :documentation "The runaway cap on agents started by one plan.")
   (max-items-per-call
    :type min-one-number :default 4096
    :documentation "The runaway cap on items one call may carry.")))

;;; ---------------------------------------------------------------------------
;;; The default child runner
;;;;

(defun subagent-child-runner (engine)
  "A runner that starts one child through the subagent runtime ENGINE was given.

Answers `(VALUES VALUE NIL)' on a completed child and `(VALUES NIL TEXT)' when the
child failed, which is the plan's per-item null.  Infrastructure failures (no
runtime, no provider, a refused start) signal instead, because those are fatal to
the run rather than to the item."
  (lambda (request)
    (let ((runtime (workflow-ptc-subagents engine)))
      (unless runtime
        (workflow-fail "AGENT_START"
                       "no subagent runtime is mounted; supply one to the workflow engine"))
      (let* ((provider
               (or (getf request :provider)
                   (workflow-ptc-config-provider (engine-config engine))))
             (run (handler-case
                      (subagent-runtime-start
                       runtime provider
                       (append (list :parent (getf request :parent)
                                     :label (getf request :label)
                                     :prompt (vector (list :type :text :text (getf request :prompt))))
                               (when (getf request :schema)
                                 (list :output-schema (getf request :schema)))))
                    (workflow-error (condition) (error condition))
                    (error (condition)
                      (workflow-fail "AGENT_START" "agent call could not start: ~a" condition)))))
        (unwind-protect
             (multiple-value-bind (result result-error)
                 (job-completion-await (subagent-run-result run))
               (cond
                 (result-error (values nil (princ-to-string result-error)))
                 ((subagent-result-structured-p result) (values (subagent-result-structured result) nil))
                 (t (values (output-text (subagent-result-output result)) nil))))
          (handler-case (progn (funcall (subagent-run-dispose run))) (error (condition) (declare (ignore condition)) nil)))))))

;;; ---------------------------------------------------------------------------
;;; The service
;;;;

(defclass workflow-ptc (workflow-engine-base)
  ((configuration :initarg :configuration :initform nil
                  :reader workflow-ptc-configuration)
   (subagents :initarg :subagents :initform nil
              :reader workflow-ptc-subagents)
   (config :initform nil :accessor engine-config)
   (runner :initform nil :accessor engine-runner))
  (:default-initargs :name :workflow-ptc :dependencies '())
  (:documentation
   "Executes an orchestration plan by fanning out subagents, provided to the tree
as `workflow-engine'.

The service is the seam's abstract engine: `start' validates the request, publishes
the six `workflow/*' events, and answers a settled run.  CONFIGURATION is the
composition's validated WORKFLOW-PTC-CONFIG, SUBAGENTS the subagent runtime a
default child runner starts through, and EMITTER/WARN are the inherited event
capabilities.  ACTIVATE stores the configuration; DEACTIVATE runs every inherited
disposer in reverse.

Mounting it is the composition's choice; the standard profile cuts the workflow
family, and a deployment that wants it adds the row."))

(defun make-workflow-ptc (&rest initargs)
  "Construct a WORKFLOW-PTC service from INITARGS."
  (apply #'make-instance 'workflow-ptc initargs))

(defun workflow-ptc-disposers (engine)
  "The disposers ENGINE's activation recorded, newest first."
  (eikonal.harness.native.service:service-disposers engine))

(defmethod activate ((engine workflow-ptc))
  "Store ENGINE's validated configuration before it can start a run."
  (call-next-method)
  (setf (engine-config engine) (workflow-ptc-configuration engine))
  engine)

(defun %workflow-aborted-p (signal)
  (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal)))

(defun %call-agent (engine parent call signal)
  "Run one plan CALL, answering `(VALUES VALUE FAILED-P)' and counting it."
  (when (%workflow-aborted-p signal)
    (workflow-fail "CANCELLED" "the workflow run was cancelled"))
  (let ((runner (or (engine-runner engine) (subagent-child-runner engine))))
    (multiple-value-bind (value failure)
        (funcall runner (append call (list :parent parent :signal signal)))
      (if failure
          (values :null t)
          (values value nil)))))

(defun %plan-result-value (value)
  "VALUE as the run's JSON result: the port's `:null' marker reads as JSON null."
  (if (eq value :null) :null value))

(defun execute-plan (engine run plan parent signal)
  "Walk PLAN, answering `(VALUES RESULT-VALUE AGENTS-STARTED)'.

A fatal workflow failure propagates; a cancelled signal ends the walk with CANCELLED."
  (let* ((config (engine-config engine))
         (max-agents (workflow-ptc-config-max-total-agents config))
         (max-items (workflow-ptc-config-max-items-per-call config))
         (started 0)
         (results '()))
    (labels ((call-one (call)
               (assert-agent-cap started max-agents)
               (incf started)
               (%call-agent engine parent call signal)))
      (dolist (step (getf plan :steps))
        (push (ecase (getf step :kind)
                (:phase
                 (workflow-emit-event engine "workflow/phase"
                                      (workflow-run-into-json run)
                                      (getf step :title))
                 :null)
                (:log
                 (workflow-emit-event engine "workflow/log"
                                      (workflow-run-into-json run)
                                      (getf step :message))
                 :null)
                (:agent (%plan-result-value (call-one (getf step :call))))
                (:parallel
                 (let ((calls (getf step :calls)))
                   (assert-item-cap (length calls) max-items "parallel()")
                   (coerce (loop for call in calls
                                 collect (%plan-result-value (call-one call)))
                           'vector)))
                (:pipeline
                 (let ((items (getf step :items))
                       (calls (getf step :calls)))
                   (assert-item-cap (length items) max-items "pipeline()")
                   (coerce
                    (loop for item in items
                          collect (coerce
                                   (loop for call in calls
                                         for stage from 0
                                         for prompt = (format nil "~a~%~%Input (JSON): ~a"
                                                              (getf call :prompt)
                                                              (json-stringify item))
                                         collect (%plan-result-value
                                                  (call-one (list* :prompt prompt (cddr call)))))
                                   'vector))
                    'vector))))
              results))
      (values (coerce (nreverse results) 'vector) started))))

;;; ---------------------------------------------------------------------------
;;; start
;;;;

(defun workflow-run-into-json (run)
  "RUN's identity as an event payload: its id and its meta block."
  (list :id (workflow-run-id run)
        :meta (workflow-meta-to-json (workflow-run-meta run))))

(defmethod workflow-engine-start ((engine workflow-ptc) request)
  "Validate REQUEST and execute it, answering a settled run.

META and PLAN are plain JSON data.  A refusal before the body runs signals the seam's
WORKFLOW-ERROR and publishes no `workflow/start'; a run that starts publishes one
`workflow/start' and exactly one `workflow/end', whatever settles it."
  (let* ((meta (workflow-meta-from-json (getf request :meta)))
         (plan (plan-from-json (getf request :plan)))
         (run (make-workflow-run :id (eikonal.harness.util.crypto:random-uuid) :meta meta))
         (info (workflow-run-into-json run)))
    (workflow-emit-event engine "workflow/start" info)
    (handler-case
        (multiple-value-bind (value started)
            (execute-plan engine run plan (getf request :parent) (getf request :signal))
          (setf (workflow-run-agents-started run) started)
          (setf (workflow-run-status run) :completed
                (workflow-run-value run) value)
          (workflow-emit-event engine "workflow/end" info
                               (list :stop-reason :completed
                                     :agents-started (workflow-run-agents-started run)))
          run)
      (workflow-error (condition)
        (let ((cancelled (equal "CANCELLED" (workflow-error-code condition))))
          (setf (workflow-run-status run) (if cancelled :cancelled :error)
                (workflow-run-error run) (workflow-error-message condition))
          (workflow-emit-event engine "workflow/end" info
                               (list :stop-reason (if cancelled :cancelled :error)
                                     :error (workflow-error-message condition)
                                     :agents-started (workflow-run-agents-started run)))
          run))
      (error (condition)
        (setf (workflow-run-status run) :error
              (workflow-run-error run) (princ-to-string condition))
        (workflow-emit-event engine "workflow/end" info
                             (list :stop-reason :error
                                   :error (princ-to-string condition)
                                   :agents-started (workflow-run-agents-started run)))
        run))))
