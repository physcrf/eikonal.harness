;;;; index.lisp --- PTC execution, selected by the composition
;;;;
;;;; Port of `@deepseek-ai/dsh-tool-executor-ptc/src/index.ts'.  The executor
;;;; presents one `run_code` transport instead of the whole capability list, and
;;;; the registry's collapse denies a model-direct call naming anything else.  The
;;;; transport, its schema, and the prompt sections stay in
;;;; EIKONAL.HARNESS.CORE.TOOLS (see this system's long description); what lives
;;;; here is the decision to present them.

(in-package #:eikonal.harness.core.tool-executor-ptc)

(defclass ptc-executor (tool-executor)
  ((registry :initarg :registry :reader %ptc-executor-registry))
  (:documentation
   "PTC presentation: one `run_code' transport, every capability reached inside it.

The class is a selection, not an implementation: the registry already owns the
transport, the SDK projection, and the dispatch denial, and this object says that
this deployment runs them.  Selecting it flips the deployment mode, which is what
every one of those reads."))

(defun make-ptc-executor (registry)
  "A PTC executor over REGISTRY, the one that will answer DESCRIBE."
  (make-instance 'ptc-executor :registry registry))

(defmethod tool-executor-mode ((executor ptc-executor))
  "PTC presents the program-running transport and denies direct tool calls."
  :ptc)

(defmethod tool-executor-describe ((executor ptc-executor) definitions)
  "Only the reserved transport is callable directly under PTC.

DEFINITIONS still reach the model — through the generated SDK section the PTC mode
registers — so they are not dropped, only kept out of the direct declaration list."
  (declare (ignore definitions))
  (list :schemas (vector (tool-runtime-transport-schema (%ptc-executor-registry executor)))
        :known-names (list +run-code-name+)))

(defmethod tool-executor-execute ((executor ptc-executor) input)
  "Run INPUT's calls through the shared batch scheduler.

The collapse itself is the registry's: with the deployment mode at `:ptc',
`%collapses-p' denies every model-direct name but the transport, so a call that
reaches this method has either been denied already or is a nested sub-dispatch."
  (execute-tool-batch (getf input :ctx)
                      (getf input :turn)
                      (getf input :step)
                      (getf input :calls)
                      (getf input :signal)
                      (getf input :accept-context)
                      (getf input :pool)
                      :tool-set (getf input :tool-set)))

;;; ---------------------------------------------------------------------------
;;; The PTC plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class ptc-tool-executor () ()
  ;; The runtime is a required injection: an executor with no backend would
  ;; present a transport every call fails on, so the row waits for one instead.
  :inject (list +tool-runtime-service-name+ +ptc-runtime-service-name+))

(defmethod cordis:activate ((plugin ptc-tool-executor) scope)
  "Select PTC execution for the deployment this plugin mounts in.

Selecting it moves the deployment mode to `:ptc', which re-registers the collapse
and SDK prompt sections together with the executor.  A composition that mounts this
row and the native one has stated two answers, which TOOL-RUNTIME-SET-EXECUTOR
refuses."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (config (cordis:lifecycle-plugin-config plugin))
         (registry (cordis:context-get ctx +tool-runtime-service-name+))
         (cap (getf config :max-parallel-sub-calls)))
    ;; The overlap cap belongs to this row since 0.2.1-rc.3: the tools row refuses
    ;; it.  It is set before the executor, because selecting PTC re-registers the
    ;; transport and reads the cap then.
    (when cap
      (tool-runtime-set-max-parallel-sub-calls registry cap))
    (cordis:context-effect
     ctx
     (lambda ()
       (tool-runtime-set-executor registry (make-ptc-executor registry)))
     "toolExecutorPtc.apply()")))
