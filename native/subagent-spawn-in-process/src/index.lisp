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
;;;;
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     SUBAGENT-SPAWN-IN-PROCESS-SERVICE: the subagent runtime is a constructor
;;;;     argument, so no body or lifecycle method resolves a service through
;;;;     `cordis:context-get'.  ACTIVATE validates the configuration, registers
;;;;     the provider, and keeps the registration's disposer; DEACTIVATE
;;;;     withdraws it in reverse order.

(in-package #:eikonal.harness.native.subagent-spawn-in-process)

(alexandria:define-constant +spawn-provider-name+ "spawn"
  :test #'equalp
  :documentation "The provider key a spawn backend registers under unless configured otherwise.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default (schemastery:schema-string) +spawn-provider-name+)))
  "The service's configuration shape: the registry name to register under.

The default is the original's `'spawn''; a deployment that mounts two in-process
backends states a name for at least one of them, and the port's registry refuses a
duplicate rather than shadowing.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-subagent-spawn-in-process-config (config)
  "Validate and default CONFIG, or refuse it with the schema's issues.

The plugin's `:config' channel ran VALIDATE-CONFIG before activation; a native
service has no such channel, so ACTIVATE resolves through here instead.  An
unusable configuration is refused before a provider is registered, which leaves
the runtime untouched."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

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

(defun apply-subagent-spawn-in-process (runtime config)
  "Register this backend's provider on RUNTIME and answer its disposer.

RUNTIME is the subagent runtime instance the composition supplies, and CONFIG is
the row's own configuration.  The configuration is resolved here, so both the
service's ACTIVATE and a host that composes the provider by hand register under
a usable name; the answer is the registration's Cordis effect disposer, which
the service owns."
  (let ((resolved (resolve-subagent-spawn-in-process-config config)))
    (subagent-runtime-register-provider
     runtime
     (spawn-provider (getf resolved :provider-name)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service subagent-spawn-in-process-service
    (:documentation
     "The in-process `spawn' subagent backend.

RUNTIME is the subagent runtime the provider registers on and CONFIGURATION the
deployment's registry name; both are constructor arguments, so the service never
looks a service up.  ACTIVATE registers the provider and keeps the registration's
disposer; DEACTIVATE withdraws it.")
  ((runtime :initarg :runtime :reader subagent-spawn-in-process-service-runtime)
   (configuration :initarg :configuration :initform nil
                  :reader subagent-spawn-in-process-service-configuration)
   (disposers :initform '() :accessor subagent-spawn-in-process-service-disposers)))

(defmethod activate ((service subagent-spawn-in-process-service))
  "Register the in-process `spawn' subagent backend.

The configuration is resolved first, so a deployment with an unusable provider
name registers nothing at all."
  (setf (subagent-spawn-in-process-service-disposers service)
        (list (apply-subagent-spawn-in-process
               (subagent-spawn-in-process-service-runtime service)
               (subagent-spawn-in-process-service-configuration service))))
  service)

(defmethod deactivate ((service subagent-spawn-in-process-service))
  (dolist (dispose (reverse (subagent-spawn-in-process-service-disposers service)))
    (funcall dispose))
  (setf (subagent-spawn-in-process-service-disposers service) '())
  (values))
