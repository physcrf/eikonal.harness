;;;; index.lisp --- the out-of-process ACP subagent backend
;;;;
;;;; Port of `subagent-acp/src/index.ts'.
;;;;
;;;; Each child has its own process, session, model, and tools, so it shares no
;;;; Cordis context and advertises no parent-enforced start capabilities; the one
;;;; thing it reads off the request's parent is the session's workspace cwd.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The entry point is APPLY-SUBAGENT-ACP
;;;;     The original's `apply' export collides with CL:APPLY, the naming
;;;;     EIKONAL.HARNESS.SUBAGENT.SUBAGENT-SPAWN-IN-PROCESS already follows.
;;;;   The `cwd' member is the path validation this port already carries
;;;;     `fromNodePath' plus the two filesystem probes are VALIDATE-CONFIGURED-CWD
;;;;     and RESOLVE-CHILD-CWD from the subagent seam, which is the same pair the
;;;;     in-process backends use.

(in-package #:eikonal.harness.subagent.subagent-acp)

(defparameter +default-provider-name+ "acp"
  "The provider name a deployment gets unless it states one.")

(defconstant +max-timer-delay-ms+ 2147483647
  "The largest delay a host timer takes, which is what a grace must fit.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-string) 1)
          +default-provider-name+)
         :command (schemastery:schema-required
                   (schemastery:schema-min (schemastery:schema-string) 1))
         :args (schemastery:schema-default
                (schemastery:schema-array (schemastery:schema-string))
                (vector))
         :cwd (schemastery:schema-string)
         :permission (schemastery:schema-default
                      (schemastery:schema-union
                       (list (schemastery:schema-const "allow")
                             (schemastery:schema-const "reject")))
                      "reject")
         ;; A string-keyed dict: omission is the empty overlay, which the
         ;; schema's own empty default already spells.
         :env (schemastery:schema-dict (schemastery:schema-string)
                                       (schemastery:schema-is 'string))
         :dispose-eof-grace-ms (schemastery:schema-default
                                (schemastery:schema-number)
                                +default-dispose-eof-grace-ms+)
         :dispose-grace-ms (schemastery:schema-default
                            (schemastery:schema-number)
                            +default-dispose-grace-ms+)))
  "The plugin's configuration shape: how to spawn and drive the child ACP agent.

`:COMMAND' is the one required member; the two graces must be positive finite
numbers no greater than a host timer's ceiling, which APPLY-SUBAGENT-ACP asserts
because a direct call bypasses the schema.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %configured (config key default)
  "CONFIG's KEY, or DEFAULT when a direct call omitted it."
  (let ((value (getf config key)))
    (if (null value) default value)))

(defun %assert-grace (name value)
  "Assert one configured grace is a positive finite number within the timer ceiling."
  (unless (and (numberp value) (plusp value) (<= value +max-timer-delay-ms+))
    (error "subagent-acp: ~a must be a positive finite number no greater than ~a"
           name +max-timer-delay-ms+))
  value)

(defun %env-overlay (env)
  "The spawn spec's environment overlay for the configured ENV map."
  (loop for (key value) on (or env '()) by #'cddr
        collect (cons key value)))

(defun %child-cwd (request)
  "The child's working directory: the parent session's own workspace.

The configured override is validated once at load and passed beside this, which is
the original's `configured ?? parentCwd' split."
  (let* ((parent (getf request :parent))
         (parent-cwd (session-header-cwd (session-header (agent-session parent)))))
    (when (null parent-cwd)
      (error (concatenate
              'string
              "subagent-acp: no working directory for the child — configure `cwd' or "
              "delegate from a parent session that has one")))
    (resolve-child-cwd "subagent-acp" nil parent-cwd)))

(defun acp-provider (name ctx config configured-cwd)
  "The ACP provider under NAME, over CTX's subprocess service and CONFIG.

The provider advertises no start-time capabilities: an out-of-process child cannot
honor `agentOptions', `outputSchema', `maxDepth', `toolFilter', or `persona', and
the service refuses such a request before `start' runs."
  (let ((subprocess (cordis:context-get ctx +subprocess-service-name+))
        (overlay (%env-overlay (getf config :env)))
        (command (getf config :command))
        (args (%configured config :args '()))
        (permission (%configured config :permission "reject"))
        (eof-grace (%configured config :dispose-eof-grace-ms
                                +default-dispose-eof-grace-ms+))
        (grace (%configured config :dispose-grace-ms +default-dispose-grace-ms+)))
    (make-subagent-provider
     :name name
     :capabilities no-start-capabilities
     :inherits-parent-context nil
     :start
     (lambda (request)
       (let ((cwd (handler-case
                      (if configured-cwd
                          configured-cwd
                          (%child-cwd request))
                    (error (condition)
                      (cordis:logger-warn
                       (cordis:context-logger ctx) "~a"
                       (format nil "subagent-acp \"~a\": child start failed: ~a" name condition))
                      (error (acp-configuration-failure condition))))))
         (start-acp-run
          request
          (list :command command
                :args args
                :cwd cwd
                :permission permission
                :env overlay
                :dispose-eof-grace-ms eof-grace
                :dispose-grace-ms grace
                :spawn (lambda (spec) (subprocess-spawn subprocess spec))
                :on-error (lambda (error stop-reason)
                            (cordis:logger-warn
                             (cordis:context-logger ctx) "~a"
                             (format nil "subagent-acp \"~a\": child run failed (~a): ~a"
                                     name stop-reason error))))))))))

(defun apply-subagent-acp (ctx config)
  "Register the ACP provider on CTX's subagent runtime.

Answers the registration, which the plugin's fiber owns."
  (%assert-grace "disposeEofGraceMs"
                 (%configured config :dispose-eof-grace-ms
                              +default-dispose-eof-grace-ms+))
  (%assert-grace "disposeGraceMs"
                 (%configured config :dispose-grace-ms +default-dispose-grace-ms+))
  (when (equal "" (getf config :cwd))
    (error (concatenate
            'string
            "subagent-acp: config cwd must not be empty — omit the key to inherit the "
            "parent session cwd")))
  (subagent-runtime-register-provider
   (cordis:context-get ctx +subagents-service-name+)
   (acp-provider (%configured config :provider-name +default-provider-name+)
                 ctx config
                 ;; Interpret a relative configured cwd against the launch
                 ;; directory once, at load, and refuse a bad directory here.
                 (and (getf config :cwd)
                      (validate-configured-cwd "subagent-acp" (getf config :cwd))))))

(cordis:defplugin-class subagent-acp () ()
  :inject (list +subagents-service-name+ +subprocess-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin subagent-acp) scope)
  "Register the out-of-process ACP subagent backend.

The injected services make activation conditional on the subagent runtime and the
subprocess seam, so a deployment without either never loads this backend."
  (declare (ignore scope))
  (apply-subagent-acp (cordis:lifecycle-plugin-ctx plugin)
                      (cordis:lifecycle-plugin-config plugin)))
