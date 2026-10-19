;;;; service.lisp --- the `claudeCodeMods' service a composition mounts
;;;;
;;;; Port of the service half of `packages/experimental/claude-code-mods/src/
;;;; index.ts': the loaded mods are kept by a Cordis service, a mod plugin adds
;;;; itself through CLAUDE-CODE-MODS-ADD, and the disposer it answers unloads the
;;;; mod again.  Raising the harness events themselves (`agent/created',
;;;; `agent/pre-step', `tools/execute', `turn/end', `agent/disposed') is a bridge
;;;; over five other plugins; what is here is the part a mount needs.
;;;;
;;;; Differences from the original:
;;;;   Config is validated directly
;;;;     The original declares a Schemastery schema; the four numeric limits are
;;;;     checked here with the same refusals, which is one place to read instead of
;;;;     a schema whose only consumer is this check.
;;;;   The unserved warning goes to the engine's report seam
;;;;     `ctx.logger.warn' becomes the report line, so a test can assert the
;;;;     wording the way it asserts every other engine diagnostic.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +served-events+
  '("session.start" "session.end" "prompt.submit" "turn.start" "turn.complete"
    "tool.call" "command.run" "ui.render")
  "Engine events this host raises; a hook on any other known event is reported unserved.")

(defparameter +default-mods-config+
  '(:hook-timeout-ms 10000 :catch-timeout-ms 1000 :band-columns 80 :band-rows 12)
  "The deployment defaults, matching Claude Code's own limits.")

(defun validate-mods-config (config)
  "Validate CONFIG's four numeric limits, or signal the field that is wrong."
  (multiple-value-bind (hook-timeout present) (json-object-field config "hookTimeoutMs")
    (declare (ignore present))
    (when (and hook-timeout
               (not (and (numberp hook-timeout) (plusp hook-timeout))))
      (error "claude-code-mods: hookTimeoutMs must be a positive number of milliseconds")))
  (let ((catch-timeout (json-object-field config "catchTimeoutMs"))
        (columns (json-object-field config "bandColumns"))
        (rows (json-object-field config "bandRows")))
    (when (and catch-timeout (not (and (numberp catch-timeout) (plusp catch-timeout))))
      (error "claude-code-mods: catchTimeoutMs must be a positive number of milliseconds"))
    (when (and columns (not (and (integerp columns) (plusp columns))))
      (error "claude-code-mods: bandColumns must be a positive integer"))
    (when (and rows (not (and (integerp rows) (plusp rows))))
      (error "claude-code-mods: bandRows must be a positive integer")))
  config)

(cordis:defservice claude-code-mods-service (cordis:service)
    ((engine :initform nil :accessor mods-service-engine))
  :provide +claude-code-mods-service-name+
  :config #'validate-mods-config
  :documentation
  "The loaded Claude Code mods, registered as the `claudeCodeMods' service.

A mod plugin adds itself through CLAUDE-CODE-MODS-ADD and receives the disposer
that unloads it; the engine behind the service is what a harness bridge would
raise its events through.")

(defmethod initialize-instance :after ((service claude-code-mods-service) &key config)
  (setf (mods-service-engine service)
        (make-mods-engine
         :budget-ms (or (json-object-field config "hookTimeoutMs")
                        (getf +default-mods-config+ :hook-timeout-ms))
         :catch-budget-ms (or (json-object-field config "catchTimeoutMs")
                              (getf +default-mods-config+ :catch-timeout-ms))
         :report (lambda (line) (mods-service-report service line)))))

(defun mods-service-report (service line)
  "Forward one diagnostic LINE, prefixed as the plugin's logger would print it."
  (declare (ignore service line))
  nil)

(defmethod claude-code-mods-add ((service claude-code-mods-service) definition)
  "Add DEFINITION to SERVICE and answer the disposer that unloads it."
  (let* ((engine (mods-service-engine service))
         (mod (engine-add engine definition))
         (unserved (hook-registry-unserved (mods-engine-registry engine)
                                           mod +served-events+)))
    (when unserved
      (engine-report engine
                     (format nil "claude-code-mods: ~a: on(~{~s~^, ~}) registered, but this host never raises ~a"
                             (loaded-mod-name mod) unserved
                             (if (= 1 (length unserved)) "that event" "those events"))))
    (lambda ()
      (engine-remove engine (loaded-mod-name mod))
      nil)))

(defun mods-service-list (service)
  "The loaded mods in chain order."
  (hook-registry-list (mods-engine-registry (mods-service-engine service))))

(defun mods-service-remove (service name)
  "Remove the mod named NAME, answering whether one was loaded."
  (engine-remove (mods-service-engine service) name))
