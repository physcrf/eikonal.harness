;;;; index.lisp --- PTC execution, selected by the composition
;;;;
;;;; Port of `@deepseek-ai/dsh-tool-executor-ptc/src/index.ts'.  The executor
;;;; presents one `run_code' transport instead of the whole capability list, and
;;;; the registry's collapse denies a model-direct call naming anything else.  The
;;;; transport, its schema, and the prompt sections stay in
;;;; EIKONAL.HARNESS.NATIVE.TOOLS (see this system's long description); what lives
;;;; here is the decision to present them.
;;;;
;;;; Ported from EIKONAL.HARNESS.CORE.TOOL-EXECUTOR-PTC with the registration
;;;; changed: the tool registry and the row's overlap cap arrive as constructor
;;;; arguments, no `cordis:context-get' resolves a service, and the disposer
;;;; TOOL-RUNTIME-SET-EXECUTOR answered is what DEACTIVATE calls.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The row is a native service, not a Cordis plugin
;;;;     The plugin class and its `cordis:activate' tail become
;;;;     PTC-TOOL-EXECUTOR-SERVICE: ACTIVATE applies the cap and selects the
;;;;     executor, keeping the disposer; DEACTIVATE runs it.  A service that is
;;;;     unloaded leaves the registry with no executor, which is the same
;;;;     no-selection state the plugin's context effect left.
;;;;
;;;;   The PTC runtime injection is gone from the row
;;;;     The plugin declared `:inject (tool-runtime ptc-runtime)' so a deployment
;;;;     could not mount an executor with no backend.  A native service's
;;;;     dependencies are native service names, and the PTC provider is still a
;;;;     Cordis service; the composition mounts the runtime beside this row.  The
;;;;     registry keeps enforcing the requirement at use time —
;;;;     REQUIRE-PTC-RUNTIME refuses prompt assembly or `run_code' execution
;;;;     without a provider — and the test fixture mounts one, as the tree does.
;;;;
;;;;   The configuration arrives as an initarg
;;;;     The plugin read `:max-parallel-sub-calls' from its Cordis config.  Here
;;;;     it is the PTC-TOOL-EXECUTOR-SERVICE-MAX-PARALLEL-SUB-CALLS slot, set by
;;;;     the composition root, so the service no longer knows the plugin config
;;;;     protocol.  As in the original, the cap is applied before the executor and
;;;;     is not withdrawn on deactivate: it is a registry setting the row owns for
;;;;     the deployment, not a registration with a disposer.

(in-package #:eikonal.harness.native.tool-executor-ptc)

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
                      :tool-set (getf input :tool-set)
                      ;; The registry is the one this executor selected itself;
                      ;; the live agent registry arrives in the loop's input
                      ;; plist and is forwarded unchanged.
                      :registry (%ptc-executor-registry executor)
                      :agents (getf input :agents)))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service ptc-tool-executor-service
    (:documentation
     "PTC execution, selected for the deployment this service mounts in.

REGISTRY is the tool registry the selection lands in, injected by the composition
root.  MAX-PARALLEL-SUB-CALLS is the row's overlap cap, or NIL to leave the
registry's own value alone.  ACTIVATE applies the cap and selects the executor,
keeping the disposer TOOL-RUNTIME-SET-EXECUTOR answered; DEACTIVATE runs it, so an
unloaded row leaves no executor behind.")
  ((registry :initarg :registry :reader ptc-tool-executor-service-registry)
   (max-parallel-sub-calls :initarg :max-parallel-sub-calls :initform nil
                           :reader ptc-tool-executor-service-max-parallel-sub-calls)
   (disposer :initform nil :accessor ptc-tool-executor-service-disposer)))

(defmethod activate ((service ptc-tool-executor-service))
  "Select PTC execution for the deployment SERVICE is mounted in.

Selecting it moves the deployment mode to `:ptc', which re-registers the collapse
and SDK prompt sections together with the executor.  A composition that mounts this
row and the native one has stated two answers, which TOOL-RUNTIME-SET-EXECUTOR
refuses.

The overlap cap is set first, because selecting PTC re-registers the transport and
reads the cap then — the order the original's ACTIVATE states."
  (let ((registry (ptc-tool-executor-service-registry service))
        (cap (ptc-tool-executor-service-max-parallel-sub-calls service)))
    (when cap
      (tool-runtime-set-max-parallel-sub-calls registry cap))
    (setf (ptc-tool-executor-service-disposer service)
          (tool-runtime-set-executor registry (make-ptc-executor registry))))
  service)

(defmethod deactivate ((service ptc-tool-executor-service))
  "Run the selection's disposer, leaving the registry with no executor."
  (let ((disposer (ptc-tool-executor-service-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (ptc-tool-executor-service-disposer service) nil))
    (values)))
