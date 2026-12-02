;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry most of the file.  FAKE-TERMINAL is a terminal handle the
;;;; suite drives by hand: its output is a real pipe the case writes octets into,
;;;; its exit is a latch the case sets, and its foreground group, signals, and
;;;; termination are recorded.  The other is the deployment: a context carrying the
;;;; agent registry, the PTY registry, the projection registry, a recording sandbox,
;;;; and the policy service — the composition a backend spawns inside.

(in-package #:eikonal.harness.native.terminal-bash/tests)

(def-suite terminal-bash-suite
  :description "The persistent shell PTY backend: the streaming sanitizer, the narrow protocol responder, the bounded scrollback, the session's readiness contract, the backend's spawn, and the service's registration.")

(in-suite terminal-bash-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.  These three
;;; take the condition as a value and are the ones the rest of the checkout uses.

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

(defun wait-until (predicate &key (seconds 10))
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

(defun make-scratch-dir (&optional (prefix "dsh-terminal-bash-"))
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
  "Remove the scratch tree PATH, answering T when it is gone.

A cleanup that cannot finish says so here and now rather than leaving a tree
behind quietly."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; The configuration every session case runs under
;;; ---------------------------------------------------------------------------

(defun test-config (&rest overrides)
  "The resolved configuration the upstream session spec states, plus OVERRIDES.

Every bound is small so a case settles in milliseconds, which is the same
budget the original's fake-timer config spends."
  (let ((base (list :backend-type "shell"
                    :shell-dialect :bash
                    :shell-path +default-bash-shell+
                    :shell-args #()
                    :rows 24 :cols 80
                    :scrollback-lines 10 :scrollback-max-bytes 128
                    :max-read-bytes 64
                    :poll-interval-ms 10 :exact-probe-after-ms 20
                    :idle-silence-ms 50 :handoff-grace-ms 10
                    :timeout-ms 1500 :dispose-grace-ms 50)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf base key) value))
    base))

;;; ---------------------------------------------------------------------------
;;; A pipe, and the terminal handle over it
;;; ---------------------------------------------------------------------------

(defun make-pipe-pair ()
  "Answer (VALUES READ-STREAM WRITE-FD) for a fresh pipe.

The read end is wrapped as the binary stream the seam declares, and the write end
stays a descriptor so a case can push octets into it and close it to end the
output.  Nothing reads the wrapped stream — the session reads the descriptor — so
its own buffer stays empty."
  (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
    (values (sb-sys:make-fd-stream read-fd :input t
                                          :element-type '(unsigned-byte 8)
                                          :name "fake terminal output")
            write-fd)))

(defun pipe-write-octets (fd octets)
  "Write every one of OCTETS to FD, and answer the count."
  (let ((length (length octets))
        (offset 0))
    (loop while (< offset length)
          do (incf offset
                   (sb-sys:with-pinned-objects (octets)
                     (sb-posix:write fd
                                     (sb-sys:sap+ (sb-sys:vector-sap octets) offset)
                                     (- length offset)))))
    length))

(defclass fake-terminal (subprocess-terminal-handle)
  ((write-fd :initarg :write-fd :reader fake-terminal-write-fd)
   (writes :initform '() :accessor %fake-writes)
   (kills :initform '() :accessor %fake-kills)
   (groups :initform '() :accessor %fake-groups)
   (foreground-pgid :initform 456 :accessor fake-terminal-foreground-pgid)
   (input-waiting :initform nil :accessor fake-terminal-input-waiting)
   (inspect-error :initform nil :accessor fake-terminal-inspect-error)
   (write-hook :initform nil :accessor fake-terminal-write-hook)
   (inspect-hook :initform nil :accessor fake-terminal-inspect-hook)
   (throw-write :initform nil :accessor fake-terminal-throw-write)
   (throw-kill :initform nil :accessor fake-terminal-throw-kill)
   (terminate-error :initform nil :accessor fake-terminal-terminate-error)
   (auto-exit :initform t :accessor fake-terminal-auto-exit)
   (output-closed :initform nil :accessor %fake-output-closed)
   (exited :initform nil :accessor %fake-exited)
   (outcome :initform nil :accessor %fake-outcome)
   (lock :initform (sb-thread:make-mutex :name "fake terminal") :reader %fake-lock)
   (queue :initform (sb-thread:make-waitqueue :name "fake terminal")
          :reader %fake-queue))
  (:documentation
   "A terminal handle a case drives by hand.

WRITES, KILLS, and GROUPS are recorded in call order and read oldest first, so a
case asserts on the order the session did things rather than on the order the
locks happened to release."))

(defun make-fake-terminal (&key (pid 123))
  "A fake terminal that is live, at its own prompt, and answers SIGTERM by exiting."
  (multiple-value-bind (stream write-fd) (make-pipe-pair)
    (make-instance 'fake-terminal :pid pid :output stream :write-fd write-fd)))

(defun fake-terminal-writes (terminal)
  "The strings written to TERMINAL, oldest first."
  (reverse (%fake-writes terminal)))

(defun fake-terminal-kills (terminal)
  "The termination signals TERMINAL recorded, oldest first."
  (reverse (%fake-kills terminal)))

(defun fake-terminal-groups (terminal)
  "The (PGID SIGNAL) pairs delivered to TERMINAL's foreground, oldest first."
  (reverse (%fake-groups terminal)))

(defun emit-octets (terminal octets)
  "Push OCTETS into TERMINAL's output pipe."
  (pipe-write-octets (fake-terminal-write-fd terminal) octets))

(defun emit-string (terminal text)
  "Push TEXT's UTF-8 octets into TERMINAL's output pipe."
  (emit-octets terminal (sb-ext:string-to-octets text :external-format :utf-8)))

(defun emit-prompt (terminal)
  "Push bash's controlled prompt, marker and all, into TERMINAL's output pipe."
  (emit-string terminal
               (concatenate 'string
                            (string #\Escape) "]133;D;0" (string (code-char 7))
                            +controlled-prompt+)))

(defun end-output (terminal)
  "End TERMINAL's output pipe, without exiting the process."
  (sb-thread:with-mutex ((%fake-lock terminal))
    (unless (%fake-output-closed terminal)
      (setf (%fake-output-closed terminal) t)
      (handler-case (sb-posix:close (fake-terminal-write-fd terminal))
        (sb-posix:syscall-error () nil))))
  nil)

(defun fake-terminal-exit (terminal &key (exit-code 0) signal)
  "End TERMINAL's output and settle it, as a top-level exit does.

SIGNAL is the signal that killed it, or NIL for an ordinary exit; the outcome's
exit code is NIL whenever a signal is stated, which is the shape the seam's
vocabulary gives a signalled process."
  (end-output terminal)
  (sb-thread:with-mutex ((%fake-lock terminal))
    (unless (%fake-exited terminal)
      (setf (%fake-exited terminal) t
            (%fake-outcome terminal) (list :exit-code (if signal nil exit-code)
                                           :signal signal))
      (sb-thread:condition-broadcast (%fake-queue terminal))))
  nil)

(defmethod subprocess-terminal-write ((terminal fake-terminal) data)
  (let ((hook (fake-terminal-write-hook terminal)))
    (when hook (funcall hook data)))
  (when (fake-terminal-throw-write terminal)
    (error "write failed"))
  (sb-thread:with-mutex ((%fake-lock terminal))
    (push data (%fake-writes terminal)))
  nil)

(defmethod subprocess-terminal-resize ((terminal fake-terminal) cols rows)
  (declare (ignore terminal cols rows))
  nil)

(defmethod subprocess-terminal-inspect-activity ((terminal fake-terminal))
  (declare (ignore terminal))
  (list :state :unknown :revision 0))

(defmethod subprocess-terminal-inspect-foreground ((terminal fake-terminal))
  ;; The hook runs before the scripted error so a case can act *during* the
  ;; inspection, which is the window the send thread's own pre-write check of the
  ;; caller's signal cannot see.
  (let ((hook (fake-terminal-inspect-hook terminal)))
    (when hook (funcall hook)))
  (let ((error (fake-terminal-inspect-error terminal)))
    (when error (error error))
    (let ((pgid (fake-terminal-foreground-pgid terminal)))
      (when pgid
        (list :process-group-id pgid
              :input-waiting (fake-terminal-input-waiting terminal))))))

(defmethod subprocess-terminal-signal-foreground ((terminal fake-terminal) signal)
  (let ((foreground (subprocess-terminal-inspect-foreground terminal)))
    (unless foreground
      (error "cannot resolve foreground process group for terminal ~a"
             (subprocess-terminal-pid terminal)))
    (let ((pgid (getf foreground :process-group-id)))
      (when (and (eq signal :sigkill) (eql pgid (subprocess-terminal-pid terminal)))
        (error "refusing to SIGKILL the terminal shell; terminate the terminal session instead"))
      (sb-thread:with-mutex ((%fake-lock terminal))
        (push (list pgid signal) (%fake-groups terminal)))
      pgid)))

(defmethod subprocess-terminal-done ((terminal fake-terminal))
  (sb-thread:with-mutex ((%fake-lock terminal))
    (loop until (%fake-exited terminal)
          do (sb-thread:condition-wait (%fake-queue terminal) (%fake-lock terminal)))
    (%fake-outcome terminal)))

(defmethod subprocess-terminal-terminate ((terminal fake-terminal))
  (let ((error (fake-terminal-terminate-error terminal)))
    (when error (error error)))
  (when (fake-terminal-throw-kill terminal)
    (error "kill failed"))
  (sb-thread:with-mutex ((%fake-lock terminal))
    (push "SIGTERM" (%fake-kills terminal)))
  (when (fake-terminal-auto-exit terminal)
    (fake-terminal-exit terminal :signal :sigterm))
  nil)

;;; ---------------------------------------------------------------------------
;;; Sessions
;;; ---------------------------------------------------------------------------

(defun open-session (&rest overrides)
  "A live session over a fresh fake terminal, and that terminal."
  (let ((terminal (make-fake-terminal)))
    (values (make-local-pty-session terminal (apply #'test-config overrides))
            terminal)))

(defun wait-for-active (session &key (seconds 5))
  "Wait until SESSION has a send in flight, and answer it or NIL."
  (wait-until (lambda () (pty-session-active session)) :seconds seconds))

(defun start-send (session text submit &key signal)
  "Start one exclusive send on SESSION, spelled the way the seam spells it."
  (terminal-backend-session-start-send
   session (list :text text :submit submit :signal signal)))

(defun wait-for-write (terminal text &key (seconds 5))
  "Wait until TERMINAL has recorded a write of TEXT."
  (wait-until (lambda () (member text (fake-terminal-writes terminal) :test #'equal))
              :seconds seconds))

(defun send-then-prompt (session terminal text submit)
  "Start a send and deliver the controlled prompt once its write has landed.

Readiness evidence is reset a second time immediately before a non-empty write, so
a prompt that arrives earlier is discarded — which is deliberate, because output
still draining from the previous command must not read as this send's prompt.  The
original's specs await a microtask for the same reason; here the write itself is
the synchronization point."
  (let ((operation (start-send session text submit)))
    (when (plusp (length text))
      (wait-for-write terminal
                      (concatenate 'string text
                                   (if submit (string #\Return) ""))))
    (emit-prompt terminal)
    operation))

(defun initialize-session (session terminal)
  "Bring SESSION to its first prompt, answering what PTY-SESSION-INITIALIZE answered.

The prompt is written once the send is in flight, because a real shell prints it
when it becomes interactive and a case must not race the readiness contract it is
there to exercise."
  (let ((driver (sb-thread:make-thread
                 (lambda ()
                   (wait-for-active session)
                   (emit-prompt terminal))
                 :name "test prompt driver")))
    (unwind-protect (pty-session-initialize session)
      (sb-thread:join-thread driver))))

(defun close-session (session &optional (reason "test cleanup"))
  "Close SESSION, swallowing the failure a case is not asserting on."
  (handler-case (terminal-backend-session-close session reason)
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defclass recording-sandbox (sandbox-provider)
  ((calls :initform '() :accessor %recording-sandbox-calls)
   (prefix :initform #("/sandbox" "--") :accessor recording-sandbox-prefix)
   (argv-override :initform nil :accessor recording-sandbox-argv-override))
  (:documentation
   "A sandbox provider that records what it was asked to confine.

The original's `RecordingSandbox' answers `argv: ['/sandbox', '--', ...argv]' and
records the call; the prefix is a slot here so a case can state a different one."))

(defun recording-sandbox-calls (provider)
  "The confine calls PROVIDER recorded, oldest first."
  (reverse (%recording-sandbox-calls provider)))

(defmethod sandbox-confine ((provider recording-sandbox) argv policy &optional signal)
  (declare (ignore signal))
  (setf (%recording-sandbox-calls provider)
        (append (%recording-sandbox-calls provider)
                (list (list :argv argv :policy policy))))
  (list :argv (or (recording-sandbox-argv-override provider)
                  (concatenate 'vector (recording-sandbox-prefix provider) argv))
        :enforcement :full
        :denial-signatures #()
        :runner-failure-rules #()))

(defclass stub-subprocess (subprocess-runtime)
  ((spec :initform nil :accessor stub-subprocess-spec)
   (terminal :initarg :terminal :initform nil :accessor stub-subprocess-terminal))
  (:documentation
   "A subprocess provider that answers an already-built terminal and records the spec.

The port's backend resolves the provider through the `subprocess' service name, so
this is mounted as a plugin exactly as the local backend is mounted in a
deployment."))

(defmethod subprocess-spawn-terminal ((runtime stub-subprocess) spec)
  (setf (stub-subprocess-spec runtime) spec)
  (or (stub-subprocess-terminal runtime) (make-fake-terminal)))

(defclass stub-session (terminal-backend-session)
  ((initialized :initform nil :accessor stub-session-initialized)
   (initialize-error :initarg :initialize-error :initform nil
                     :accessor stub-session-initialize-error)
   (closed :initform '() :accessor %stub-session-closed)
   (close-error :initarg :close-error :initform nil
                :accessor stub-session-close-error))
  (:documentation
   "A session whose startup and close a case can watch and break.

The original hands its backend a `{ initialize }' stand-in for exactly this, so the
backend's spawn can be tested without a live shell."))

(defun stub-session-closed (session)
  "The close reasons SESSION recorded, oldest first."
  (reverse (%stub-session-closed session)))

(defmethod pty-session-initialize ((session stub-session) &optional signal)
  (declare (ignore signal))
  (when (stub-session-initialize-error session)
    (error (stub-session-initialize-error session)))
  (setf (stub-session-initialized session) t)
  nil)

(defmethod terminal-backend-session-close ((session stub-session) reason)
  (setf (%stub-session-closed session)
        (append (%stub-session-closed session) (list reason)))
  (when (stub-session-close-error session)
    (error (stub-session-close-error session)))
  nil)

(defmethod terminal-backend-session-status ((session stub-session))
  (declare (ignore session))
  (list :kind :running))

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber.

Cordis records a startup failure on the fiber instead of signalling out of the
load, so a case that means to observe the failure calls FIBER-AWAIT."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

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

(defun mount-stub-subprocess (ctx)
  "Mount the stub subprocess provider over CTX, provided under the seam's key.

The source loaded `stub-subprocess' by plugin name because the seam's base class was
a Cordis service.  The native seam is a plain native service, so an instance is
constructed and mounted through the compat adapter."
  (eikonal.harness.test-support.subprocess-testkit:mount-native-subprocess
   ctx (make-instance 'stub-subprocess :name :stub-subprocess)))

(defun boot-deployment (&key (mode :workspace-write) (workspace-root "/workspace")
                             (sandbox t) (subprocess nil))
  "Mount the services a backend spawns inside, and answer the root context.

The projection registry comes first because the policy service takes the registry
instance as a constructor argument and registers its mode fold when activated.
The session store is mounted by default: a session that is not entered into it
publishes no events at all, and the sandbox-mode fence watches exactly those."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    ;; The agent registry injects the projection registry, so the projection
    ;; registry is mounted first: the native PTY service takes the agent registry
    ;; as a constructor argument, and an unresolved injection would leave that
    ;; argument NIL.
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (mount-native-terminal ctx)
    (when sandbox (plug ctx 'recording-sandbox))
    (when subprocess (mount-stub-subprocess ctx))
    (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
     ctx (list :mode mode :workspace-root workspace-root))
    ctx))

(defun terminals (ctx)
  "The PTY registry mounted on CTX."
  (eikonal.harness.native.compat:host-service ctx +terminals-service-name+))

;;; ---------------------------------------------------------------------------
;;; The native service under test
;;; ---------------------------------------------------------------------------

(defun terminal-bash-services (ctx)
  "The instances the native shell service is constructed from.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  The terminal registry and the policy owner are required; the sandbox
and subprocess providers are optional, because `:danger-full-access' consults
neither and a fixture that only needs the registration need not mount them."
  (list :terminals (eikonal.harness.native.compat:host-service
                    ctx +terminals-service-name+)
        :sandbox-policy (eikonal.harness.native.compat:host-service
                         ctx +sandbox-policy-service-name+)
        :sandbox (handler-case
                     (eikonal.harness.native.compat:host-service
                      ctx +sandbox-service-name+)
                   (error () nil))
        :subprocess (handler-case
                        (eikonal.harness.native.compat:host-service
                         ctx +subprocess-service-name+)
                      (error () nil))))

(defun mount-terminal-bash-fiber (ctx &optional config)
  "Mount the native shell service through the compat bridge, answering its fiber.

This is the raw mount: a refused configuration leaves the fiber in `:failed' state
instead of re-signalling, which is what the refusal cases assert on."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (apply #'make-terminal-bash-service
                      (append (terminal-bash-services ctx)
                              (list :configuration config))))
         :provide nil)))

(defun mount-terminal-bash (ctx &optional config)
  "Mount the native shell service over CTX's instances, as a row does.

The bridge constructs the service from TERMINAL-BASH-SERVICES and provides nothing
to the surrounding tree: the backend registers itself in the terminal registry, so
a scoped mount behaves like the source plugin's.  Answers the plugin's fiber, whose
disposal withdraws the backend.  A refused configuration is re-signalled here, as
PLUG does for a failed plugin load."
  (let ((fiber (mount-terminal-bash-fiber ctx config)))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun subprocess-provider (ctx)
  "The subprocess provider mounted on CTX, read through the adapter's lookup."
  (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+))

(defun sandbox-provider-of (ctx)
  "The sandbox provider mounted on CTX, or NIL."
  (handler-case
      (eikonal.harness.native.compat:host-service ctx +sandbox-service-name+)
    (error () nil)))

(defun policy-of (ctx)
  "The policy service mounted on CTX, read through the adapter's lookup."
  (eikonal.harness.native.compat:host-service ctx +sandbox-policy-service-name+))

(defclass test-agent (agent)
  ((ctx :initarg :ctx :initform nil :accessor test-agent-ctx)
   (inbox :initform nil))
  (:documentation
   "A live agent over one session, with the members this module never reads defaulted."))

(defun agent-header (id cwd)
  "The minimal current session header for ID, over CWD when one is stated."
  (list* :version +session-format-version+
         :id id :created-at 0 :is-seeded nil
         (when cwd (list :cwd cwd))))

(defun make-agent (ctx id &key cwd)
  "A stub agent named ID whose context is a fresh owner scope, and that scope.

The scope is a plugin of its own, which is what makes the owner-cleanup effect
installable and its disposal observable.  When CTX carries a session store the
session is entered through it, so its events dispatch on the owner's own scope —
which is what a deployment does and what the sandbox-mode fence observes."
  (let* ((fiber (plug ctx (lambda (inner config)
                            (declare (ignore inner config))
                            nil)))
         (owner-ctx (cordis:fiber-ctx fiber))
         (store (eikonal.harness.native.compat:host-service
                 ctx +sessions-service-name+))
         (session (if store
                      (session-store-create store owner-ctx id
                                            (list :meta (agent-header id cwd)))
                      (session-create id :header (agent-header id cwd))))
         (agent (make-instance 'test-agent
                               :id id
                               :session session
                               :ctx owner-ctx)))
    (agent-registry-register
     (eikonal.harness.native.compat:host-service ctx +agents-service-name+)
     ctx agent)
    (values agent fiber)))

(defun spawn-spec (owner &key cwd (session-id "pty-1") signal)
  "One terminal backend spawn spec for OWNER, spelled the way the registry spells it."
  (list :session-id session-id
        :owner owner
        :type "shell"
        :cwd cwd
        :signal signal))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status.  Every scratch
directory the run created is removed first, so the shell fixtures' home directories
do not accumulate."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'terminal-bash-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness persistent shell PTY backend Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness persistent shell PTY backend test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
