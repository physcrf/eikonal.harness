;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first is the assertion and scratch
;;;; helpers every suite in this checkout shares.  The second is the deployment: a
;;;; context carrying the tool registry, the PTY registry, the agent registry, the
;;;; session store, the projection registry, the sandbox policy, and — because the
;;;; `bash' tool drives a REAL shell here — the shell backend over the local
;;;; subprocess provider, with a scratch HOME so an interactive bash writes
;;;; nothing to the real one.  The module is mounted as a native service through
;;;; the compat bridge: its constructor receives the tool and terminal instances
;;;; HOST-SERVICE resolves, and `:provide nil' keeps it a pure tool row.

(in-package #:eikonal.harness.native.tool-bash-persistent/tests)

(def-suite tool-bash-persistent-suite
  :description "The native persistent-bash service: the marker vocabulary and output formatting, the owner-scoped shell table, the command execution loop, the tool definition, and the service's registration and disposal.")

(in-suite tool-bash-persistent-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun wait-until (predicate &key (seconds 20))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-tool-bash-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun raw-config (&rest overrides)
  "A raw configuration, plus OVERRIDES."
  (let ((config (list :backend-type "shell" :timeout-ms 5000 :max-output-chars 200)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf config key) value))
    config))

(defun schema-resolved (&rest overrides)
  "RAW-CONFIG's answer after the schema, or an error naming the issues."
  (multiple-value-bind (value issues) (check-config (apply #'raw-config overrides))
    (when issues
      (error "the test configuration did not validate: ~s" issues))
    value))

(defun resolved (&rest overrides)
  "The resolved configuration over the test's overrides."
  (resolve-config (apply #'schema-resolved overrides)))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defclass local-backend (bash-terminal-backend)
  ((runtime :initarg :runtime :reader local-backend-runtime)
   (home :initarg :home :reader local-backend-home))
  (:documentation
   "The shell backend over the real local subprocess provider.

The spec the backend builds is handed to the provider with one addition — a scratch
HOME — because an interactive shell reads an inputrc and writes a history file."))

(defmethod backend-spawn-terminal ((backend local-backend) spec)
  (subprocess-spawn-terminal
   (local-backend-runtime backend)
   (append spec
           (list :env (append (spawn-terminal-spec-env spec)
                              (list (cons "HOME" (local-backend-home backend))))))))

(defun boot-deployment (&key home (tools t) (config nil))
  "Mount the services the tool runs inside, and answer the root context.

The order is the dependency order: the tool registry injects the prompt registry,
the policy service takes the projection registry instance as a constructor
argument and registers its mode fold when activated, and the shell backend
resolves the subprocess provider and the policy owner at spawn time.

HOME, when stated, registers a real shell backend under the `shell' type with that
scratch directory as the child's home.  A deployment that only inspects the tool
needs no backend at all."
  (let ((ctx (cordis:make-context)))
    (plug ctx 'agent-registry)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess ctx)
    (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
     ctx (list :mode :danger-full-access :workspace-root "/tmp"))
    (mount-native-terminal ctx)
    (when home
      (terminal-register-backend
       (terminals ctx)
       (shell-backend-over ctx home (or config (resolved)))))
    (when tools
      (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
      (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx))
    ctx))

(defun mount-native-terminal (ctx)
  "Mount a fresh native PTY registry over CTX and answer the plugin's fiber.

The source loaded the registry by plugin name, and its constructor read `ctx.agents'
from the root.  The native registry is a plain native service whose agent registry
is a constructor argument, so the adapter mounts an instance and maps its service
name onto +TERMINALS-SERVICE-NAME+."
  (let* ((agents (eikonal.harness.native.compat:host-service ctx +agents-service-name+))
         (service (make-terminal-session-service :agents agents))
         (name (eikonal.harness.native.service:service-name service)))
    (unless name
      (error "mount-native-terminal: ~a has no service name" service))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list service)
           :provide (list (cons name +terminals-service-name+))))))

(defun terminals (ctx)
  "The PTY registry mounted on CTX."
  (eikonal.harness.native.compat:host-service ctx +terminals-service-name+))

(defun tool-runtime-of (ctx)
  "The tool registry mounted on CTX."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun subprocess-provider (ctx)
  "The subprocess provider mounted on CTX, read through the adapter's lookup."
  (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+))

(defun policy-of (ctx)
  "The policy service mounted on CTX, read through the adapter's lookup."
  (eikonal.harness.native.compat:host-service ctx +sandbox-policy-service-name+))

;;; ---------------------------------------------------------------------------
;;; Mounting the native service
;;; ---------------------------------------------------------------------------

(defun tool-bash-persistent-services (ctx)
  "The instances the native persistent-bash service is constructed from.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  Both services are required: the table owns the PTY registry and the tool
registers into the tool registry, so a composition missing either cannot construct
the service at all."
  (list :tools (eikonal.harness.native.compat:host-service
                ctx +tool-runtime-service-name+)
        :terminals (eikonal.harness.native.compat:host-service
                    ctx +terminals-service-name+)))

(defun mount-tool-bash-persistent-fiber (ctx &optional config)
  "Mount the service through the compat bridge and answer the plugin's fiber.

This is the raw mount: a refused configuration leaves the fiber in `:failed' state
instead of re-signalling, which is what the refusal case asserts on."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-tool-bash-persistent-service
                :context ctx
                :services (tool-bash-persistent-services ctx)
                :configuration config))
         :provide nil)))

(defun mount-tool-bash-persistent (ctx &optional config)
  "Mount the native persistent-bash service over CTX's instances, as a row does.

The bridge constructs the service from TOOL-BASH-PERSISTENT-SERVICES and provides
nothing to the surrounding tree: the tool registers itself into the tool registry,
so a scoped mount behaves like the source plugin's.  Answers the plugin's fiber,
whose disposal stops the service, withdraws the tool, and closes every shell the
table still owns.  A refused configuration is re-signalled here, as PLUG does for a
failed plugin load."
  (let ((fiber (mount-tool-bash-persistent-fiber ctx config)))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defclass test-agent (agent)
  ((ctx :initarg :ctx :initform nil :accessor test-agent-ctx)
   (inbox :initform nil))
  (:documentation
   "A live agent over one session, with the members this module never reads defaulted."))

(defun make-agent (ctx id &key cwd)
  "A stub agent named ID whose context is a fresh owner scope, and that scope."
  (let* ((fiber (plug ctx (lambda (inner config)
                            (declare (ignore inner config))
                            nil)))
         (owner-ctx (cordis:fiber-ctx fiber))
         (store (cordis:context-get ctx +sessions-service-name+))
         (meta (list* :version +session-format-version+
                      :id id :created-at 0 :is-seeded nil
                      (when cwd (list :cwd cwd))))
         (session (session-store-create store owner-ctx id (list :meta meta)))
         (agent (make-instance 'test-agent
                               :id id
                               :session session
                               :ctx owner-ctx)))
    (agent-registry-register (cordis:context-get ctx +agents-service-name+) ctx agent)
    (values agent fiber)))

(defun shell-backend-over (ctx home config)
  "The shell backend over CTX's real provider, running CONFIG and HOME."
  (make-instance 'local-backend
                 :type (getf config :backend-type)
                 :terminals (terminals ctx)
                 :sandbox-policy (policy-of ctx)
                 :subprocess (subprocess-provider ctx)
                 :runtime (subprocess-provider ctx)
                 :home home
                 :config (list* :rows 24 :cols 80
                                :scrollback-lines 10000
                                :scrollback-max-bytes 4194304
                                :max-read-bytes 262144
                                :poll-interval-ms 25
                                :exact-probe-after-ms 200
                                :idle-silence-ms 30000
                                :handoff-grace-ms 500
                                :dispose-grace-ms 3000
                                :shell-path "/bin/bash"
                                :shell-args #("--noprofile" "--norc" "-i")
                                :shell-dialect :bash
                                config)))

(defun tool-exec (agent &key signal)
  "The execution record a tool body reads: the owner and the cancellation signal."
  (list :agent agent :signal (or signal (make-abort-signal))))

(defun run-tool (definition agent command &key signal)
  "Call DEFINITION's body with COMMAND for AGENT, spelled the way the framework does."
  (funcall (json-object-field definition "execute")
           (list "command" command)
           (tool-exec agent :signal signal)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, and removes every scratch directory the run
created — including the shell fixtures' home directories."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'tool-bash-persistent-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness native persistent-bash tool Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness native persistent-bash tool test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
