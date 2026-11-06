;;;; index.lisp --- the profile-named Codex subagent provider
;;;;
;;;; Port of `subagent-codex/src/index.ts'.
;;;;
;;;; Every accepted run starts a fresh Codex app-server in the delegating
;;;; Session's workspace and publishes only after an ephemeral thread exists.  The
;;;; child is out of process, so it shares no Cordis context and advertises no
;;;; parent-enforced start capabilities; the one thing it reads off the request's
;;;; parent is the session's workspace cwd.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The command and its arguments are configuration
;;;;     Upstream always runs the `@openai/codex' package-local wrapper.  This
;;;;     port states `command' (default `codex') and `args' (default
;;;;     `app-server --stdio'), and resolves the command through the subprocess
;;;;     seam's own PATH search — the port has no npm package graph to read a
;;;;     wrapper path from.
;;;;   The environment map is a string-keyed plist
;;;;     `z.dict(z.string())' is SCHEMA-DICT with string keys here, which is the
;;;;     same spelling the spawn spec's alist takes, so the overlay is one
;;;;     conversion rather than a rename.
;;;;   The entry point is APPLY-SUBAGENT-CODEX
;;;;     The original's `apply' export collides with CL:APPLY, the naming
;;;;     EIKONAL.HARNESS.SUBAGENT.SUBAGENT-SPAWN-IN-PROCESS already follows.

(in-package #:eikonal.harness.subagent.subagent-codex)

(defparameter +default-provider-name+ "codex"
  "The provider name a deployment gets unless it states one.")

(defparameter +default-command+ "codex"
  "The app-server executable a deployment gets unless it states one.

Resolved through the subprocess seam's PATH search at each start, since this port
has no package-local wrapper path to pin.")

(defparameter +default-args+ '("app-server" "--stdio")
  "The arguments that put the command into its stdio app-server mode.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider-name
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-string) 1)
          +default-provider-name+)
         :model (schemastery:schema-min (schemastery:schema-string) 1)
         ;; A string-keyed dict, because the wire names are strings and the spawn
         ;; spec's environment overlay is the same shape.
         :env (schemastery:schema-dict (schemastery:schema-string)
                                       (schemastery:schema-is 'string))
         :permission-mode
         (schemastery:schema-default
          (schemastery:schema-union
           (mapcar #'schemastery:schema-const +codex-permission-modes+))
          +default-codex-permission-mode+)
         :command (schemastery:schema-default (schemastery:schema-string) +default-command+)
         :args (schemastery:schema-default
                (schemastery:schema-array (schemastery:schema-string))
                (coerce +default-args+ 'vector))
         :dispose-grace-ms (schemastery:schema-default
                            (schemastery:schema-number)
                            +default-dispose-grace-ms+)))
  "The plugin's configuration shape: the registry name, the optional native model,
the child environment overlay, the fixed non-interactive permission mode, the
app-server command, and the termination grace.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %configured (config key default)
  "CONFIG's KEY, or DEFAULT when the deployment omitted it.

Schemastery fills every defaulted member when the loader validates a deployment's
configuration, and it cannot for a programmatic `apply' — the original's own
`config.x ?? DEFAULT' fallbacks, which is why they are stated here rather than
only in the schema."
  (let ((value (getf config key)))
    (if (null value) default value)))

(defun %env-overlay (env)
  "The spawn spec's environment overlay for the configured ENV map."
  (loop for (key value) on (or env '()) by #'cddr
        collect (cons key value)))

(defun %child-cwd (request)
  "The child's working directory: the delegating parent session's own workspace."
  (let* ((parent (getf request :parent))
         (cwd (session-header-cwd (session-header (agent-session parent)))))
    (when (null cwd)
      (error (concatenate
              'string
              "subagent-codex: no working directory for the child — delegate from a "
              "parent session that has one")))
    (handler-case (resolve-child-cwd "subagent-codex" nil cwd)
      (error (condition)
        (when (abort-signal-aborted-p (getf request :signal))
          (error "subagent-codex: request was aborted before app-server startup"))
        (error (codex-startup-failure condition))))))

(defun codex-provider (name ctx config)
  "The Codex provider under NAME, over CTX's subprocess service and CONFIG.

The provider advertises no start-time capabilities, because an out-of-process
child cannot honor `agentOptions', `outputSchema', `maxDepth', `toolFilter', or
`persona' — the service refuses such a request before `start' runs."
  (let ((subprocess (cordis:context-get ctx +subprocess-service-name+))
        (overlay (%env-overlay (getf config :env)))
        (command (%configured config :command +default-command+))
        (args (%configured config :args +default-args+))
        (model (getf config :model))
        (permission-mode (%configured config :permission-mode
                                      +default-codex-permission-mode+))
        (dispose-grace-ms (%configured config :dispose-grace-ms
                                       +default-dispose-grace-ms+)))
    (make-subagent-provider
     :name name
     :capabilities no-start-capabilities
     :inherits-parent-context nil
     :start
     (lambda (request)
       (start-codex-run
        request
        (list :cwd (%child-cwd request)
              :command command
              :args args
              :model model
              :permission-mode permission-mode
              :env overlay
              :dispose-grace-ms dispose-grace-ms
              :spawn (lambda (spec) (subprocess-spawn subprocess spec))
              :resolve-executable (lambda (executable env)
                                    (subprocess-resolve-executable subprocess executable env))
              :on-error (lambda (error stop-reason)
                          (cordis:logger-warn
                           (cordis:context-logger ctx) "~a"
                           (format nil "subagent-codex \"~a\": child run failed (~a): ~a"
                                   name stop-reason error)))))))))

(defun apply-subagent-codex (ctx config)
  "Register one profile-named Codex provider on CTX's subagent runtime.

Answers the registration, which the plugin's fiber owns."
  (let ((grace (%configured config :dispose-grace-ms +default-dispose-grace-ms+)))
    (assert-positive-finite "subagent-codex" "disposeGraceMs" grace)
    (when (> grace +max-timer-delay-ms+)
      (error "subagent-codex: disposeGraceMs must be no greater than ~a"
             +max-timer-delay-ms+)))
  (subagent-runtime-register-provider
   (cordis:context-get ctx +subagents-service-name+)
   (codex-provider (%configured config :provider-name +default-provider-name+)
                   ctx config)))

(cordis:defplugin-class subagent-codex () ()
  :inject (list +subagents-service-name+ +subprocess-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin subagent-codex) scope)
  "Register the profile-named Codex subagent backend.

The injected services make activation conditional on the subagent runtime and the
subprocess seam, so a deployment without either never loads this backend."
  (declare (ignore scope))
  (apply-subagent-codex (cordis:lifecycle-plugin-ctx plugin)
                        (cordis:lifecycle-plugin-config plugin)))
