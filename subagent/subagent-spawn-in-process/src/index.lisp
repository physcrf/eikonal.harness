;;;; index.lisp --- the in-process SPAWN subagent backend
;;;;
;;;; Port of `subagent-spawn-in-process/src/index.ts'.
;;;;
;;;; The cheapest transport: every child is a fresh agent on the same Cordis
;;;; context — its own session, its own system prompt, zero parent conversation —
;;;; created and driven by the shared in-process driver, and torn down by the
;;;; agent factory's own quiescent teardown.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A provider is a seam plist, not a class
;;;;     The original's `SpawnInProcessProvider' is a class whose `start' and
;;;;     `prepareContinuable' are methods, because a method's presence is how its
;;;;     interface states an optional capability.  The port's seam states the same
;;;;     thing with a plist: `:START' is the one required operation and
;;;;     `:PREPARE-CONTINUABLE' is present exactly when the provider serves
;;;;     continuable creation.  This backend serves both.
;;;;
;;;;   The continuable contribution answers a plist, not a promise
;;;;     `Promise.resolve({})' is the empty contribution — no seed, because a
;;;;     spawned child starts fresh.  The port answers the plist itself; the
;;;;     continuation manager reads it synchronously.

(in-package #:eikonal.harness.subagent.subagent-spawn-in-process)

(alexandria:define-constant +spawn-provider-name+ "spawn"
  :test #'equalp
  :documentation "The provider key a spawn backend registers under unless configured otherwise.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default (schemastery:schema-string) +spawn-provider-name+)))
  "The plugin's configuration shape: the registry name to register under.

The default is the original's `'spawn''; a deployment that mounts two in-process
backends states a name for at least one of them, and the port's registry refuses a
duplicate rather than shadowing.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun spawn-provider (name)
  "The spawn PROVIDER under NAME: every start-time capability, and no inheritance.

Fresh children mean the child never sees the parent conversation, which is what
`INHERITS-PARENT-CONTEXT' states; the driver is what actually starts them."
  (make-subagent-provider
   :name name
   ;; `depthLimit' (this backend constructs the child, so it can enforce a
   ;; recursion cap), `outputSchema' (the scoped structured runtime), `agentOptions'
   ;; (merged over the parent route), and `toolFilter'/`persona' (scoped restriction
   ;; and a scoped shadowing persona section).
   :capabilities '(:agent-options :output-schema :depth-limit :tool-filter :persona)
   :inherits-parent-context nil
   :start (lambda (request)
            ;; A fresh child carries no seed; the shared driver mints the id,
            ;; stamps cwd/lineage/depth, drives the one-shot — including the
            ;; structured capture when the request carries an output schema — and
            ;; maps the result.
            (start-in-process-run request nil))
   ;; A spawned child starts fresh, so it contributes no seed; the continuation
   ;; manager owns every later operation on it.
   :prepare-continuable (lambda (request)
                          (declare (ignore request))
                          '())))

(defun apply-subagent-spawn-in-process (ctx config)
  "Register this backend's provider on CTX's subagent runtime.

Answers the registration, which the plugin's fiber owns."
  (subagent-runtime-register-provider
   (cordis:context-get ctx +subagents-service-name+)
   (spawn-provider (getf config :provider-name))))

(cordis:defplugin-class subagent-spawn-in-process () ()
  :inject (list +subagents-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin subagent-spawn-in-process) scope)
  "Register the in-process `spawn' subagent backend.

The injected service makes activation conditional on the subagent runtime, so a
deployment without one never loads this backend."
  (declare (ignore scope))
  (apply-subagent-spawn-in-process (cordis:lifecycle-plugin-ctx plugin)
                                   (cordis:lifecycle-plugin-config plugin)))
