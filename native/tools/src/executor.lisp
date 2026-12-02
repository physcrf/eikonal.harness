;;;; executor.lisp --- who describes and runs a step's tool calls
;;;;
;;;; Port of `@deepseek-ai/dsh-tools/src/executor.ts'.  A tool executor owns two
;;;; answers: how the step's capabilities are described to the model, and how the
;;;; step's raw calls are executed.  The registry keeps registration, scope views,
;;;; admission conditions, policy, and result shaping; the executor decides the
;;;; interaction (native function calling today, a program-running transport later)
;;;; and the batch's scheduling.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The protocol is CLOS, and its data is plists
;;;;     `ToolExecutor' is an interface with two methods there; here it is a class
;;;;     with two generic functions.  `ToolBatchInput' and `ToolBatchResult' are
;;;;     plain plists, which is how this port spells every wire-shaped object.
;;;;
;;;;   One executor per deployment, not one per scope
;;;;     The original selects an executor per Agent or preset scope.  This pass
;;;;     keeps a deployment-level slot, which is what every shipped profile mounts
;;;;     anyway; a scoped selection is a later step, and `tool-runtime-set-executor'
;;;;     stays the one writer so that step can widen it without changing callers.
;;;;
;;;;   The native executor is built in
;;;;     Upstream ships it as its own package and a composition must mount it.  This
;;;;     port constructs one when the registry starts (the 0.2.1 default, which is
;;;;     also what unconfigured deployments and every test composition already do)
;;;;     and replaces it when a composition states another.  The step that splits
;;;;     the PTC executor out is the one that moves the mount into the profiles.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The protocol
;;; ---------------------------------------------------------------------------

(defclass tool-executor ()
  ()
  (:documentation
   "One deployment's tool execution.

DESCRIBE answers what the model may call this step; EXECUTE runs the whole batch
and commits its results.  The registry never executes a call itself: a composition
that selected no executor cannot run tools at all, which is why
TOOL-EXECUTOR-UNAVAILABLE-ERROR exists rather than a silent native fallback."))

;;; ---------------------------------------------------------------------------
;;; The native executor
;;; ---------------------------------------------------------------------------

(defclass native-tool-executor (tool-executor)
  ((max-parallel :initarg :max-parallel :initform nil :reader %executor-max-parallel))
  (:documentation
   "Native function calling: every visible capability is declared as itself.

The batch scheduler, its ordering rules, and its cancellation behavior are the
ones EXECUTE-TOOL-BATCH implements; this class exists so the choice is a value the
composition states, not a branch inside the registry."))

(defun make-native-tool-executor (&key max-parallel)
  "A native executor whose group cap is MAX-PARALLEL, a thunk or NIL for the default."
  (make-instance 'native-tool-executor :max-parallel max-parallel))

(defmethod tool-executor-describe ((executor native-tool-executor) definitions)
  "One projected schema per definition, in the order the registry resolved them."
  (declare (ignore executor))
  (list :schemas (map 'vector (lambda (definition) (schema-of definition nil)) definitions)
        :known-names (map 'list (lambda (definition) (%definition-name definition)) definitions)))

(defmethod tool-executor-execute ((executor native-tool-executor) input)
  "Run INPUT's calls through the shared batch scheduler."
  (execute-tool-batch (getf input :ctx)
                      (getf input :turn)
                      (getf input :step)
                      (getf input :calls)
                      (getf input :signal)
                      (getf input :accept-context)
                      (getf input :pool)
                      :tool-set (getf input :tool-set)
                      ;; The registry and the live agent registry arrive in the
                      ;; loop's input plist; a composition that has not been
                      ;; taught to pass them fails here rather than reading a
                      ;; sibling service out of the surrounding tree.
                      :registry (getf input :registry)
                      :agents (getf input :agents)
                      :max-parallel (and (%executor-max-parallel executor)
                                         (funcall (%executor-max-parallel executor)))))

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(defun tool-runtime-executor (registry)
  "The executor REGISTRY dispatches through, or NIL when none is selected.

The execution form is a composition decision: there is no built-in fallback, so a
deployment that mounts no executor runs no tool.  Callers signal
TOOL-EXECUTOR-UNAVAILABLE-ERROR rather than guessing, which is what turns a
missing executor into an assembly or startup failure instead of a silent native
run — the original's `selectExecutor' answers `undefined' on the same terms."
  (%executor registry))

(defun tool-runtime-set-executor (registry executor)
  "Select EXECUTOR for REGISTRY, answering the disposer that restores native.

A second explicit selection is refused: one deployment has one executor, and the
replacement would make every later step's declaration format depend on load order.

Selecting a PTC executor also flips the deployment mode and registers the two
prompt sections that mode needs; the disposer withdraws exactly what it added and
leaves no executor, because an unloaded plugin must not leave a different
execution form behind than the one the composition stated."
  (when (%executor-explicit registry)
    (error 'tool-executor-conflict-error
           :existing (class-name (class-of (%executor registry)))))
  (let* ((mode (tool-executor-mode executor))
         (previous-mode (%default-mode registry))
         (ctx (tool-runtime-service-context registry))
         (added '()))
    (when (and (eq mode :ptc) (eq previous-mode :native))
      (let ((prompts (tool-runtime-service-system-prompt registry)))
        (setf added (list (system-prompt-section prompts ctx (collapse-section registry))
                          (system-prompt-section prompts ctx (sdk-section registry))))))
    (setf (%executor registry) executor
          (%default-mode registry) mode
          (%executor-explicit registry) t)
    (lambda ()
      (dolist (dispose added) (funcall dispose))
      (setf (%executor registry) nil
            (%default-mode registry) :native
            (%executor-explicit registry) nil)
      nil)))

(defun tool-runtime-clear-executor (registry)
  "Leave REGISTRY with no executor, so every tool batch fails until one is selected.

Not used by a shipped composition; it exists because \"no executor\" is a state the
contract names (TOOL-EXECUTOR-UNAVAILABLE-ERROR) and a test has to be able to reach
it without unmounting the service."
  (setf (%executor registry) nil
        (%executor-explicit registry) t)
  nil)

(defmethod tool-executor-mode ((executor tool-executor))
  "A new executor presents natively unless it says otherwise."
  :native)

(defmethod tool-executor-mode ((executor native-tool-executor))
  "Native function calling presents every capability as itself."
  :native)
