;;;; index.lisp --- the in-process FORK subagent backend
;;;;
;;;; Port of `subagent-fork-in-process/src/index.ts'.
;;;;
;;;; Every child runs as a fresh agent SEEDED with a prefix of the parent's
;;;; session log, so it inherits the parent's conversation instead of starting
;;;; fresh.  The seed ends at the last `turn/end`: the in-flight turn is
;;;; unbalanced and cannot be replayed as a valid child session, and before any
;;;; completed turn there is nothing to inherit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A provider is a seam plist, not a class
;;;;     See the spawn backend's header: `:START' is the required operation and
;;;;     `:PREPARE-CONTINUABLE' is present exactly when the provider serves
;;;;     continuable creation.
;;;;
;;;;   The continuable contribution answers a plist, not a promise
;;;;     `Promise.resolve(seed.length > 0 ? { seed } : {})' is the same
;;;;     contribution without the promise: the continuation manager reads it
;;;;     synchronously.
;;;;
;;;;   A log read is SESSION-EVENTS, not a deprecated snapshot
;;;;     The original calls `parent.session.snapshotEvents()', which its own
;;;;     source marks deprecated.  This port's session answers its events to a
;;;;     reader directly, and the same `seq === index' append contract applies,
;;;;     so the slice end is one past the last completed turn's sequence.
;;;;
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     SUBAGENT-FORK-IN-PROCESS-SERVICE: the subagent runtime is a constructor
;;;;     argument, so no body or lifecycle method resolves a service through
;;;;     `cordis:context-get'.  ACTIVATE validates the configuration, registers
;;;;     the provider, and keeps the registration's disposer; DEACTIVATE
;;;;     withdraws it in reverse order.

(in-package #:eikonal.harness.native.subagent-fork-in-process)

(alexandria:define-constant +fork-provider-name+ "fork"
  :test #'equalp
  :documentation "The provider key a fork backend registers under unless configured otherwise.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default (schemastery:schema-string) +fork-provider-name+)))
  "The service's configuration shape: the registry name to register under.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-subagent-fork-in-process-config (config)
  "Validate and default CONFIG, or refuse it with the schema's issues.

The plugin's `:config' channel ran VALIDATE-CONFIG before activation; a native
service has no such channel, so ACTIVATE resolves through here instead.  An
unusable configuration is refused before a provider is registered, which leaves
the runtime untouched."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

(defun completed-turn-prefix (parent)
  "The balanced completed-turn prefix of PARENT's log, as a vector.

Every event up to and including the last `turn/end': the in-flight turn is
excluded, and before any completed turn the answer is empty.  Because live
sequence numbers equal append positions, the result is a valid seed beginning at
sequence zero, which is what the factory's `:SEED' expects."
  (let* ((events (session-events (agent-session parent) 0 nil :decode nil))
         (last-end (find :turn/end events :key #'event-type :from-end t)))
    (if (null last-end)
        #()
        (subseq events 0 (1+ (event-seq last-end))))))

(defun fork-provider (name)
  "The fork PROVIDER under NAME: every start-time capability, and inheritance.

An inherited context means a child's session is seeded with the parent's
completed-turn prefix, which is what `INHERITS-PARENT-CONTEXT' states."
  (make-subagent-provider
   :name name
   :capabilities '(:agent-options :output-schema :depth-limit :tool-filter :persona)
   :inherits-parent-context t
   :start (lambda (request)
            (let ((seed (completed-turn-prefix (getf request :parent))))
              ;; Only pass a seed when there is a completed turn to inherit: an
              ;; empty seed is a fresh child, and passing it would mark the
              ;; session seeded for nothing.
              (start-in-process-run request
                                    (when (plusp (length seed))
                                      (list :seed seed)))))
   ;; The fork prefix is captured ONCE, at creation: it becomes part of the
   ;; child's own durable transcript, so a later cold resume replays that prefix
   ;; instead of re-forking the parent's newer history.
   :prepare-continuable (lambda (request)
                          (let ((seed (completed-turn-prefix (getf request :parent))))
                            (when (plusp (length seed))
                              (list :seed seed))))))

(defun apply-subagent-fork-in-process (runtime config)
  "Register this backend's provider on RUNTIME and answer its disposer.

RUNTIME is the subagent runtime instance the composition supplies, and CONFIG is
the row's own configuration.  The configuration is resolved here, so both the
service's ACTIVATE and a host that composes the provider by hand register under a
usable name; the answer is the registration's Cordis effect disposer, which the
service owns."
  (let ((resolved (resolve-subagent-fork-in-process-config config)))
    (subagent-runtime-register-provider
     runtime
     (fork-provider (getf resolved :provider-name)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service subagent-fork-in-process-service
    (:documentation
     "The in-process `fork' subagent backend.

RUNTIME is the subagent runtime the provider registers on and CONFIGURATION the
deployment's registry name; both are constructor arguments, so the service never
looks a service up.  ACTIVATE registers the provider and keeps the registration's
disposer; DEACTIVATE withdraws it.")
  ((runtime :initarg :runtime :reader subagent-fork-in-process-service-runtime)
   (configuration :initarg :configuration :initform nil
                  :reader subagent-fork-in-process-service-configuration)
   (disposers :initform '() :accessor subagent-fork-in-process-service-disposers)))

(defmethod activate ((service subagent-fork-in-process-service))
  "Register the in-process `fork' subagent backend.

The configuration is resolved first, so a deployment with an unusable provider
name registers nothing at all."
  (setf (subagent-fork-in-process-service-disposers service)
        (list (apply-subagent-fork-in-process
               (subagent-fork-in-process-service-runtime service)
               (subagent-fork-in-process-service-configuration service))))
  service)

(defmethod deactivate ((service subagent-fork-in-process-service))
  (dolist (dispose (reverse (subagent-fork-in-process-service-disposers service)))
    (funcall dispose))
  (setf (subagent-fork-in-process-service-disposers service) '())
  (values))
