;;;; index.lisp --- the local shell backend and its native service
;;;;
;;;; Port of `terminal/terminal-bash/src/index.ts'.
;;;;
;;;; BASH-TERMINAL-BACKEND spawns the shared subprocess terminal primitive on an
;;;; interactive bash — confined by the resolved sandbox policy — and wraps it in
;;;; LOCAL-PTY-SESSION.  TERMINAL-BASH-SERVICE registers it under the configured
;;;; backend type and arms one fence per owner that refuses a sandbox-mode change
;;;; while that owner has a persistent terminal open or being created.
;;;;
;;;; The P3 migration: the source's `cordis:defplugin-class terminal-bash' tail is
;;;; a plain DEFINE-SERVICE class.  The terminal registry, the sandbox provider,
;;;; the policy owner, and the subprocess provider are CONSTRUCTOR ARGUMENTS of
;;;; the service and of the backend it builds; no body resolves a service through
;;;; `cordis:context-get', and the row supplies the instances through a hosted
;;;; rule.  ACTIVATE validates the configuration and registers the backend,
;;;; keeping the registration's disposer; DEACTIVATE withdraws it in reverse.
;;;; The service provides no key of its own: the backend is registered in the
;;;; terminal registry, which is what a consumer actually reads.
;;;;
;;;; Five differences from the original remain:
;;;;
;;;;   The pwsh bootstrap is not ported
;;;;     `startupSession' upstream installs a PowerShell prompt function, pins
;;;;     UTF-8 output before user input, and bounds the whole retry sequence with
;;;;     a deadline, because pwsh cannot install its prompt from the environment.
;;;;     The bash path is `initialize' and nothing else, so STARTUP-SESSION is
;;;;     that call; the pwsh half is recorded as not ported in LOG.MD's §六.
;;;;   The backend is a class whose two test seams are generic functions
;;;;     `BashTerminalBackend' takes `spawnTerminal' and `createSession' as
;;;;     constructor arguments, which its spec overrides to drive the backend
;;;;     against fakes.  A Common Lisp caller can write a method on
;;;;     BACKEND-SPAWN-TERMINAL or BACKEND-CREATE-SESSION instead of constructing
;;;;     a backend with different arguments, which is the same substitution
;;;;     without threading two function-valued slots through every caller.
;;;;   The owner fence is a weak table and a captured state object
;;;;     `sandboxModeFences' is a `WeakMap<Agent, …>' whose entry is refreshed on
;;;;     every spawn so the fence keeps watching the CURRENT service objects after
;;;;     the provider's fiber reloads.  The port keeps a weak-key table of a state
;;;;     structure for the same two reasons; the state holds the backend instance
;;;;     rather than a plugin context, because a native backend carries its
;;;;     providers directly.
;;;;   `Ter' is spelled in the child environment by hand
;;;;     `childEnvironment' builds a record; the port builds an alist, which is
;;;;     what the subprocess seam's `:env' is.
;;;;   `apply' is a service
;;;;     `export function apply(ctx, config)' plus `export const name` and
;;;;     `export const inject' are a DEFINE-SERVICE class plus the row's
;;;;     `+TERMINAL-BASH-INJECT+'.  The configuration is the row's `:config',
;;;;     validated once at ACTIVATE exactly as `check-config' plus
;;;;     `validate-config' did for the plugin.

(in-package #:eikonal.harness.native.terminal-bash)

(alexandria:define-constant +subprocess-backend-type+ "shell"
  :test #'equalp
  :documentation "The backend type a spawn request selects unless the config says otherwise.
Unused by name because the config carries it; recorded here so the default is
greppable beside the schema that applies it: see CONFIG.LISP's `:BACKEND-TYPE'.")

(alexandria:define-constant +terminal-type+ "dumb"
  :test #'equalp
  :documentation "The TERM the spawned shell and the terminal primitive are told to use.

A controlled prompt needs no screen, and the terminal seam's own child environment
sets TERM the same way.")

(alexandria:define-constant +terminal-bash-inject+
    (list +terminals-service-name+ +sandbox-policy-service-name+
          +subprocess-service-name+)
  :test #'equalp
  :documentation "The services the row must wait for, in the source plugin's own order.

A list rather than a vector: the inject resolver reads a list as service names.
The native service takes the instances as constructor arguments; this constant is
the row's dependency spelling, and the hosted rule resolves exactly these three
services from the host.  The sandbox provider is optional — `:danger-full-access'
never consults it — so it is not an injection requirement.")

;;; ---------------------------------------------------------------------------
;;; The sandbox-mode fence
;;; ---------------------------------------------------------------------------

(defstruct (sandbox-mode-fence-state
            (:constructor make-sandbox-mode-fence-state (&key backend)))
  "One owner's live fence, and the backend whose providers it observes.

BACKEND is refreshed on every spawn, so a fence installed by one service load
keeps watching whatever provider instances a later load injects."
  (backend nil))

(defparameter *sandbox-mode-fence-states* (make-hash-table :test #'eq :weakness :key)
  "Every owner the fence was armed for, keyed weakly.

An owner nothing else holds is not remembered, which is the original's `WeakMap'
and the same statement the terminal registry makes of its disposed owners.

A special variable rather than a constant: this is a process-local weak table that
the fence arms and reads, so it is mutable state, not a fixed value.")

(defun ensure-sandbox-mode-fence (backend owner)
  "Arm OWNER's sandbox-mode fence, or refresh the one already armed.

The fence belongs to the owner's own scope and not to the service's, so unloading
the provider cannot take it away: an owner that switched modes while its shell was
open would otherwise be able to do so after a reload.  The listener is therefore
deliberately not a disposer of the service; the state's BACKEND is what a reload
refreshes."
  (let ((state (gethash owner *sandbox-mode-fence-states*)))
    (if state
        (setf (sandbox-mode-fence-state-backend state) backend)
        (progn
          (setf state (make-sandbox-mode-fence-state :backend backend)
                (gethash owner *sandbox-mode-fence-states*) state)
          (cordis:context-on
           (agent-ctx owner) 'internal/dispatch
           (lambda (mode name args this-ctx)
             (declare (ignore mode this-ctx))
             (%fence-dispatch state owner name args))
           :global t)))
    nil))

(defun %fence-dispatch (state owner name args)
  "Refuse OWNER's sandbox-mode change when a persistent terminal is alive."
  (unless (string= "SESSION/EVENT" (string name))
    (return-from %fence-dispatch nil))
  (destructuring-bind (session event) args
    (unless (and (eq session (agent-session owner))
                 (eq (event-type event) :sandbox/mode))
      (return-from %fence-dispatch nil))
    (let* ((backend (sandbox-mode-fence-state-backend state))
           (policy (and backend (backend-sandbox-policy backend)))
           (terminals (and backend (backend-terminals backend)))
           (folded (and policy (sandbox-policy-override-of policy session)))
           (current (or folded (and policy (sandbox-policy-default-mode policy))))
           (next (sandbox-mode-event-mode event)))
      (when (and (not (eq next current))
                 terminals
                 (terminal-has-owner-activity terminals owner))
        (error 'sandbox-mode-fenced-error :from-mode current :to-mode next))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The child environment
;;; ---------------------------------------------------------------------------

(defun child-environment (spec)
  "The terminal-specific environment overrides SPEC's spawn carries.

The subprocess provider supplies its own scrubbed ambient base; these are
deliberate overrides layered after it.  PROMPT_COMMAND re-asserts PS1 after the
marker, because bash runs it before rendering each prompt, so a command that
overwrote the shell variable cannot make the next prompt unrecognizable."
  (let ((owner (terminal-backend-spawn-spec-owner spec)))
    (list (cons "TERM" +terminal-type+)
          (cons "PAGER" "cat")
          (cons "GIT_PAGER" "cat")
          (cons "DSH_SHELL" "1")
          (cons "DSH_SESSION_ID" (format nil "~a" (agent-id owner)))
          (cons "DSH_PTY_SESSION_ID" (terminal-backend-spawn-spec-session-id spec))
          (cons "PS1" +controlled-prompt+)
          (cons "PROMPT_COMMAND"
                (concatenate 'string
                             "printf \"\\033]133;D;%s\\007\" \"$?\"; PS1='"
                             +controlled-prompt+
                             "'"))
          (cons "BASH_SILENCE_DEPRECATION_WARNING" "1"))))

;;; ---------------------------------------------------------------------------
;;; Spawning
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already fired, or answer NIL.

A signal that carried no reason still has to become a condition, so its rendering
is signalled in that case."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

(defun spawn-argv (backend policy signal)
  "The argv SPEC's shell runs as, confined under POLICY when it must be.

Answers the configured shell verbatim under `:DANGER-FULL-ACCESS', and the
sandbox's wrapped argv under every other mode — failing closed rather than
spawning unconfined when the execution world has no `sandbox' provider."
  (let* ((config (make-terminal-bash-config (backend-config backend)))
         (argv (concatenate 'vector
                            (vector (terminal-bash-config-shell-path config))
                            (terminal-bash-config-shell-args config))))
    (when (eq (getf policy :mode) :danger-full-access)
      (return-from spawn-argv argv))
    (let ((sandbox (backend-sandbox backend)))
      (unless sandbox
        (error 'pty-sandbox-required-error :mode (getf policy :mode)))
      (getf (sandbox-confine sandbox argv policy signal) :argv))))

(defun reject-after-startup-cleanup (condition cleanup)
  "Report CONDITION after CLEANUP has run, or both when the cleanup fails too.

Only the backend knows what an unpublished session still holds, so a cleanup that
itself fails is reported through TERMINAL-BACKEND-CLEANUP-ERROR and retained
against the owner; it never returns."
  (handler-case (funcall cleanup)
    (error (cleanup-condition)
      (error 'terminal-backend-cleanup-error
             :spawn-error condition
             :cleanup-error cleanup-condition)))
  (error condition))

;;; ---------------------------------------------------------------------------
;;; The backend
;;; ---------------------------------------------------------------------------

(defclass bash-terminal-backend (terminal-backend)
  ((terminals :initarg :terminals :reader backend-terminals)
   (sandbox-policy :initarg :sandbox-policy :reader backend-sandbox-policy)
   (sandbox :initarg :sandbox :initform nil :reader backend-sandbox)
   (subprocess :initarg :subprocess :reader backend-subprocess)
   (config :initarg :config :reader backend-config))
  (:documentation
   "The local shell backend, registered under the configured type.

TERMINALS is the registry whose activity the mode fence reads, SANDBOX-POLICY the
policy owner a spawn resolves its mode through, SANDBOX the confinement provider
(NIL when the execution world has none), SUBPROCESS the provider that allocates
the terminal, and CONFIG the resolved configuration its spawns read.  Every one
of them is a constructor argument; the class resolves no service itself.")
  (:default-initargs :terminals nil :sandbox-policy nil :subprocess nil))

(defgeneric backend-spawn-terminal (backend spec)
  (:documentation
   "Allocate one terminal for SPEC and answer its handle.

The default method asks the subprocess provider the backend was constructed with.
A test overrides it to answer a handle of its own, which is how the original's
constructor argument is spelled here."))

(defmethod backend-spawn-terminal ((backend bash-terminal-backend) spec)
  (subprocess-spawn-terminal (backend-subprocess backend) spec))

(defgeneric backend-create-session (backend terminal)
  (:documentation
   "Wrap an already-spawned TERMINAL in the session this backend owns.

The default method builds a LOCAL-PTY-SESSION; a test overrides it to answer a
stand-in, which is how the original's constructor argument is spelled here."))

(defmethod backend-create-session ((backend bash-terminal-backend) terminal)
  (make-local-pty-session terminal (backend-config backend)))

(defmethod terminal-backend-spawn ((backend bash-terminal-backend) spec)
  (let ((signal (terminal-backend-spawn-spec-signal spec)))
    (%throw-if-aborted signal)
    (let* ((owner (terminal-backend-spawn-spec-owner spec))
           (policy (sandbox-policy-resolve
                    (backend-sandbox-policy backend)
                    (list :session (agent-session owner)))))
      (ensure-sandbox-mode-fence backend owner)
      (let ((argv (spawn-argv backend policy signal)))
        (%throw-if-aborted signal)
        (when (or (null argv) (zerop (length argv)) (null (aref argv 0)))
          (error 'pty-empty-argv-error))
        (let* ((config (make-terminal-bash-config (backend-config backend)))
               (terminal (backend-spawn-terminal
                          backend
                          (list :argv argv
                                :cwd (or (terminal-backend-spawn-spec-cwd spec)
                                         (getf policy :workspace-root))
                                :env (child-environment spec)
                                :rows (terminal-bash-config-rows config)
                                :cols (terminal-bash-config-cols config)
                                :terminal-type +terminal-type+
                                :grace-ms (terminal-bash-config-dispose-grace-ms config)
                                :signal signal)))
               (session nil))
          (handler-case
              (setf session (backend-create-session backend terminal))
            (error (condition)
              (reject-after-startup-cleanup
               condition
               (lambda () (subprocess-terminal-terminate terminal)))))
          (handler-case
              (pty-session-initialize session signal)
            (error (condition)
              (reject-after-startup-cleanup
               condition
               (lambda () (terminal-backend-session-close session "PTY startup failed")))))
          session)))))

(defun make-bash-terminal-backend
    (&key config terminals sandbox-policy sandbox subprocess)
  "One backend over CONFIG, using the providers it is constructed with.

CONFIG is a resolved configuration plist or a TERMINAL-BASH-CONFIG view."
  (let ((config (make-terminal-bash-config config)))
    (make-instance 'bash-terminal-backend
                   :type (terminal-bash-config-backend-type config)
                   :terminals terminals
                   :sandbox-policy sandbox-policy
                   :sandbox sandbox
                   :subprocess subprocess
                   :config config)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service terminal-bash-service
    (:documentation
     "The local persistent shell provider, registered in the terminal registry.

TERMINALS is the registry the backend registers in, SANDBOX-POLICY the policy
owner every spawn resolves its mode through, SANDBOX the optional confinement
provider, SUBPROCESS the provider that allocates terminals, and CONFIGURATION the
row's own settings plist.  All five are constructor arguments; nothing here reads
a service from a context.

ACTIVATE resolves and validates the configuration, builds the backend, and
registers it under the configured type, keeping the registration's disposer.
DEACTIVATE withdraws it in reverse, so a reload starts from an empty registry slot
and a failed ACTIVATE rolls back safely.  The service provides no key of its own:
the terminal registry is the seam a consumer reads, and the backend is what it
finds there.")
  ((terminals :initarg :terminals :initform nil
              :reader terminal-bash-service-terminals)
   (sandbox-policy :initarg :sandbox-policy :initform nil
                   :reader terminal-bash-service-sandbox-policy)
   (sandbox :initarg :sandbox :initform nil
            :reader terminal-bash-service-sandbox)
   (subprocess :initarg :subprocess :initform nil
               :reader terminal-bash-service-subprocess)
   (configuration :initarg :configuration :initform nil
                  :reader terminal-bash-service-configuration)
   (resolved-config :initform nil :accessor terminal-bash-service-config)
   (backend :initform nil :accessor terminal-bash-service-backend)
   (disposers :initform '() :accessor terminal-bash-service-disposers)))

(defmethod activate ((service terminal-bash-service))
  "Resolve the row's configuration, register the backend, and keep the disposer.

The configuration is resolved before the bounds are asserted, so the dialect
defaults are part of what gets validated — the original's own order.  A refused
configuration fails the construction of the context, which then calls DEACTIVATE
on whatever started; the disposer list makes that safe."
  (setf (terminal-bash-service-disposers service) '())
  (let* ((resolved (resolve-config
                    (check-config (terminal-bash-service-configuration service))))
         (validated (validate-config resolved))
         (backend (make-bash-terminal-backend
                   :config validated
                   :terminals (terminal-bash-service-terminals service)
                   :sandbox-policy (terminal-bash-service-sandbox-policy service)
                   :sandbox (terminal-bash-service-sandbox service)
                   :subprocess (terminal-bash-service-subprocess service))))
    (setf (terminal-bash-service-config service) validated)
    (setf (terminal-bash-service-backend service) backend)
    (setf (terminal-bash-service-disposers service)
          (list (terminal-register-backend
                 (terminal-bash-service-terminals service) backend))))
  service)

(defmethod deactivate ((service terminal-bash-service))
  "Withdraw the backend registration this service owns, in reverse.

Every disposer is idempotent, so a failed ACTIVATE rolls back safely and a second
DEACTIVATE is a no-op."
  (let ((disposers (terminal-bash-service-disposers service)))
    (setf (terminal-bash-service-disposers service) '())
    (dolist (dispose (reverse disposers))
      (funcall dispose)))
  (setf (terminal-bash-service-backend service) nil)
  (values))
