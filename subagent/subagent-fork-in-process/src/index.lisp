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

(in-package #:eikonal.harness.subagent.subagent-fork-in-process)

(alexandria:define-constant +fork-provider-name+ "fork"
  :test #'equalp
  :documentation "The provider key a fork backend registers under unless configured otherwise.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default (schemastery:schema-string) +fork-provider-name+)))
  "The plugin's configuration shape: the registry name to register under.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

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

(defun apply-subagent-fork-in-process (ctx config)
  "Register this backend's provider on CTX's subagent runtime.

Answers the registration, which the plugin's fiber owns."
  (subagent-runtime-register-provider
   (cordis:context-get ctx +subagents-service-name+)
   (fork-provider (getf config :provider-name))))

(cordis:defplugin-class subagent-fork-in-process () ()
  :inject (list +subagents-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin subagent-fork-in-process) scope)
  "Register the in-process `fork' subagent backend.

The injected service makes activation conditional on the subagent runtime, so a
deployment without one never loads this backend."
  (declare (ignore scope))
  (apply-subagent-fork-in-process (cordis:lifecycle-plugin-ctx plugin)
                                  (cordis:lifecycle-plugin-config plugin)))
