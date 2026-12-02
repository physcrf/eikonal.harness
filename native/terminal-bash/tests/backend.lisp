;;;; backend.lisp --- the backend's spawn, and the service's registration
;;;;
;;;; Port of `terminal-bash/tests/index.spec.ts'.  The original drives its backend
;;;; through a `RecordingSandbox', a `spawnTerminal' function and a `createSession'
;;;; function it hands the constructor; here the first is a provider mounted as a
;;;; plugin and the other two are generic functions a subclass overrides, which is
;;;; the substitution the port's own docstrings describe.  The pwsh cases are
;;;; dropped with the dialect; the ones that pin the async reservation's abort
;;;; window are dropped because a synchronous spawn has no such window, and the
;;;; port's README-level reading of that is in the registry's own header.

(in-package #:eikonal.harness.native.terminal-bash/tests)

(in-suite terminal-bash-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass recording-backend (bash-terminal-backend)
  ((spec :initform nil :accessor recording-backend-spec)
   (terminal :initform nil :accessor recording-backend-terminal)
   (session :initform nil :accessor recording-backend-session)
   (create-error :initform nil :accessor recording-backend-create-error))
  (:documentation
   "A backend that records the spec it spawned and answers fixtures for both halves.

TERMINAL defaults to a fresh fake; SESSION defaults to a real session over that
terminal, so a case can replace either or both."))

(defmethod backend-spawn-terminal ((backend recording-backend) spec)
  (setf (recording-backend-spec backend) spec)
  (or (recording-backend-terminal backend) (make-fake-terminal)))

(defmethod backend-create-session ((backend recording-backend) terminal)
  (when (recording-backend-create-error backend)
    (error (recording-backend-create-error backend)))
  (or (recording-backend-session backend)
      (make-local-pty-session terminal (backend-config backend))))

(defclass probe-backend (terminal-backend)
  ()
  (:documentation
   "A registry backend whose only job is to give an owner something published.

The fence reads the PTY registry's activity, so a case that means to observe it
needs a session the registry owns and nothing else."))

(defmethod terminal-backend-spawn ((backend probe-backend) spec)
  (declare (ignore spec))
  (make-instance 'stub-session :motd "probe ready" :pid nil))

(defun backend-over (ctx &rest overrides)
  "A recording backend over CTX, running the test bounds.

The providers are the instances CTX mounts, since a native backend receives them
as constructor arguments rather than resolving them from a context."
  (make-instance 'recording-backend
                 :type (or (getf overrides :backend-type) "shell")
                 :terminals (terminals ctx)
                 :sandbox-policy (policy-of ctx)
                 :sandbox (sandbox-provider-of ctx)
                 :subprocess (subprocess-provider ctx)
                 :config (apply #'test-config overrides)))

(defun env-value (spec name)
  "NAME's value in the environment SPEC carries, or NIL."
  (cdr (assoc name (spawn-terminal-spec-env spec) :test #'equal)))

(defun env-names (spec)
  "The names in the environment SPEC carries, in order."
  (mapcar #'car (spawn-terminal-spec-env spec)))

;;; ---------------------------------------------------------------------------
;;; Spawning
;;; ---------------------------------------------------------------------------

(test wraps-confined-argv-scrubs-the-environment-and-passes-every-bound
  (let* ((ctx (boot-deployment :mode :workspace-write :workspace-root "/workspace"))
         (backend (backend-over ctx :shell-args #("-i")))
         ;; The session states no cwd, so the policy falls back to the
         ;; deployment's root while the SPAWN's own cwd is the one asked for.
         (agent (make-agent ctx "agent")))
    (stub-session-for backend)
    (let ((session (terminal-backend-spawn backend (spawn-spec agent :cwd "/work"))))
      (is (eq session (recording-backend-session backend)))
      (let ((spec (recording-backend-spec backend)))
        (is (equalp #("/sandbox" "--" "/bin/bash" "-i") (spawn-terminal-spec-argv spec)))
        (is (equal "/work" (spawn-terminal-spec-cwd spec)))
        (is (eql 80 (spawn-terminal-spec-cols spec)))
        (is (eql 24 (spawn-terminal-spec-rows spec)))
        (is (equal "dumb" (spawn-terminal-spec-terminal-type spec)))
        (is (eql (getf (backend-config backend) :dispose-grace-ms)
                 (spawn-terminal-spec-grace-ms spec)))
        (is (equal "dumb" (env-value spec "TERM")))
        (is (equal "cat" (env-value spec "PAGER")))
        (is (equal "cat" (env-value spec "GIT_PAGER")))
        (is (equal +controlled-prompt+ (env-value spec "PS1")))
        (is (equal "1" (env-value spec "BASH_SILENCE_DEPRECATION_WARNING")))
        (is (equal "1" (env-value spec "DSH_SHELL")))
        (is (equal "agent" (env-value spec "DSH_SESSION_ID")))
        (is (equal "pty-1" (env-value spec "DSH_PTY_SESSION_ID")))
        (is (equal (concatenate 'string "printf \"\\033]133;D;%s\\007\" \"$?\"; PS1='"
                                +controlled-prompt+ "'")
                   (env-value spec "PROMPT_COMMAND")))
        ;; The child environment is the overrides and nothing else: whatever the
        ;; harness's own environment holds is the provider's business.
        (is (equal '("TERM" "PAGER" "GIT_PAGER" "DSH_SHELL" "DSH_SESSION_ID"
                     "DSH_PTY_SESSION_ID" "PS1" "PROMPT_COMMAND"
                     "BASH_SILENCE_DEPRECATION_WARNING")
                   (env-names spec))))
      (let ((calls (recording-sandbox-calls (sandbox-provider-of ctx))))
        (is (= 1 (length calls)))
        (is (equalp #("/bin/bash" "-i") (getf (first calls) :argv)))
        (is (equal (list :mode :workspace-write
                         :workspace-root "/workspace"
                         :session-id "agent")
                   (getf (first calls) :policy)))))))

(test resolves-the-session-mode-and-the-root-together-before-wrapping
  (let* ((ctx (boot-deployment :mode :read-only :workspace-root "/deployment-fallback"))
         (backend (backend-over ctx :shell-args #("-i")))
         (agent (make-agent ctx "agent" :cwd "/session-workspace")))
    (set-sandbox-mode (agent-session agent) :workspace-write)
    (stub-session-for backend)
    (terminal-backend-spawn backend (spawn-spec agent))
    (is (equal "/session-workspace" (spawn-terminal-spec-cwd
                                     (recording-backend-spec backend))))
    (is (equal (list :mode :workspace-write
                     :workspace-root "/session-workspace"
                     :session-id "agent")
               (getf (first (recording-sandbox-calls (sandbox-provider-of ctx))) :policy)))))

(test spawns-unconfined-under-danger-full-access
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (backend (backend-over ctx :shell-args #("-i")))
         (agent (make-agent ctx "agent")))
    (stub-session-for backend)
    (terminal-backend-spawn backend (spawn-spec agent))
    (is (equalp #("/bin/bash" "-i") (spawn-terminal-spec-argv
                                     (recording-backend-spec backend))))
    (is (equal '() (recording-sandbox-calls (sandbox-provider-of ctx))))))

(test rejects-a-confined-spawn-without-a-sandbox-provider
  (let* ((ctx (boot-deployment :mode :workspace-write :workspace-root "/workspace"
                               :sandbox nil))
         (backend (backend-over ctx))
         (agent (make-agent ctx "agent")))
    (is (signalled-with "requires a ctx.sandbox provider"
                        (lambda () (terminal-backend-spawn backend (spawn-spec agent)))))
    (is (null (recording-backend-spec backend)))))

(test rejects-an-empty-sandbox-argv
  (let* ((ctx (boot-deployment :mode :workspace-write :workspace-root "/workspace"))
         (sandbox (sandbox-provider-of ctx))
         (backend (backend-over ctx))
         (agent (make-agent ctx "agent")))
    (setf (recording-sandbox-argv-override sandbox) #())
    (is (signalled-with "sandbox returned empty argv"
                        (lambda () (terminal-backend-spawn backend (spawn-spec agent)))))
    (is (null (recording-backend-spec backend)))))

(test refuses-a-spawn-whose-signal-has-already-fired
  (let* ((ctx (boot-deployment))
         (backend (backend-over ctx))
         (agent (make-agent ctx "agent"))
         (signal (make-abort-signal)))
    (abort-signal-abort signal "cancelled before spawn")
    (is (signalled-with "cancelled before spawn"
                        (lambda () (terminal-backend-spawn
                                    backend (spawn-spec agent :signal signal)))))
    (is (null (recording-backend-spec backend)))))

(test forwards-the-terminal-allocation-signal-untouched
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (backend (backend-over ctx))
         (agent (make-agent ctx "agent"))
         (signal (make-abort-signal)))
    (stub-session-for backend)
    (terminal-backend-spawn backend (spawn-spec agent :signal signal))
    (is (eq signal (spawn-terminal-spec-signal (recording-backend-spec backend))))))

;;; ---------------------------------------------------------------------------
;;; Rollback
;;; ---------------------------------------------------------------------------

(test closes-a-failed-startup-and-reports-the-cleanup-failure-too
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (terminal (make-fake-terminal))
         (session (make-instance 'stub-session
                                 :motd "unused"
                                 :pid nil
                                 :initialize-error (make-condition
                                                    'simple-error
                                                    :format-control "startup failed")
                                 :close-error (make-condition
                                               'simple-error
                                               :format-control "cleanup failed")))
         (backend (backend-over ctx)))
    (setf (recording-backend-terminal backend) terminal
          (recording-backend-session backend) session)
    (let ((condition (signalled-condition
                      (lambda () (terminal-backend-spawn
                                  backend (spawn-spec (make-agent ctx "agent")))))))
      (is (typep condition 'terminal-backend-cleanup-error))
      (is (string= "startup failed"
                   (princ-to-string (terminal-backend-cleanup-error-spawn-error condition))))
      (is (string= "cleanup failed"
                   (princ-to-string (terminal-backend-cleanup-error-cleanup-error condition)))))))

(test closes-the-terminal-when-session-construction-fails
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (terminal (make-fake-terminal))
         (backend (backend-over ctx)))
    (setf (recording-backend-terminal backend) terminal
          (recording-backend-create-error backend)
          (make-condition 'simple-error :format-control "construction failed"))
    (is (signalled-with "construction failed"
                        (lambda () (terminal-backend-spawn
                                    backend (spawn-spec (make-agent ctx "agent"))))))
    (is (equal '("SIGTERM") (fake-terminal-kills terminal)))))

(test reports-the-original-failure-when-the-rollback-succeeds
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (terminal (make-fake-terminal))
         (session (make-instance 'stub-session
                                 :motd "unused"
                                 :pid nil
                                 :initialize-error (make-condition
                                                    'simple-error
                                                    :format-control "startup failed")))
         (backend (backend-over ctx)))
    (setf (recording-backend-terminal backend) terminal
          (recording-backend-session backend) session)
    (is (signalled-with "startup failed"
                        (lambda () (terminal-backend-spawn
                                    backend (spawn-spec (make-agent ctx "agent"))))))
    ;; The session the backend rolled back recorded the rollback reason.
    (is (equal '("PTY startup failed") (stub-session-closed session)))))

(test returns-an-initialized-session
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"))
         (session (make-instance 'stub-session :motd "ready" :pid 7))
         (backend (backend-over ctx)))
    (setf (recording-backend-session backend) session)
    (is (eq session (terminal-backend-spawn
                     backend (spawn-spec (make-agent ctx "agent")))))
    (is (not (null (stub-session-initialized session))))))

;;; ---------------------------------------------------------------------------
;;; The default session and the service
;;; ---------------------------------------------------------------------------

(test composes-the-default-local-session-around-a-spawned-terminal
  ;; The backend's own spawn-terminal is what composes the provider in, so this
  ;; case uses the unmodified backend rather than the recording stand-in.
  (let* ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"
                               :subprocess t))
         (terminal (make-fake-terminal))
         (backend (make-bash-terminal-backend
                   :config (test-config :timeout-ms 3000)
                   :terminals (terminals ctx)
                   :sandbox-policy (policy-of ctx)
                   :sandbox (sandbox-provider-of ctx)
                   :subprocess (subprocess-provider ctx)))
         (agent (make-agent ctx "agent")))
    (setf (stub-subprocess-terminal (subprocess-provider ctx)) terminal)
    ;; The shell prints its prompt once it is interactive, which is a moment after
    ;; the spawn that started it.
    (let ((driver (sb-thread:make-thread (lambda ()
                                           (sleep 0.05)
                                           (emit-prompt terminal)))))
      (let ((session (terminal-backend-spawn backend (spawn-spec agent))))
        (is (typep session 'local-pty-session))
        (is (string= +controlled-prompt+ (terminal-backend-session-motd session)))
        (close-session session))
      (sb-thread:join-thread driver))))

(test the-service-registers-the-configured-backend-type
  (let ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"
                              :subprocess t)))
    (is (equal '() (terminal-list-backends (terminals ctx))))
    (mount-terminal-bash ctx (list :backend-type "bashx"))
    (is (equal '("bashx") (terminal-list-backends (terminals ctx))))
    ;; A second registration under a live type is refused rather than shadowing.
    (let ((fiber (mount-terminal-bash-fiber ctx (list :backend-type "bashx"))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (not (null (signalled-condition (lambda () (cordis:fiber-await fiber)))))))))

(test the-service-refuses-a-configuration-whose-bounds-do-not-compose
  (let ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp"
                              :subprocess t)))
    (let ((fiber (mount-terminal-bash-fiber
                  ctx (list :max-read-bytes 8192
                            :scrollback-max-bytes 1024))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (signalled-with "must not exceed"
                          (lambda () (cordis:fiber-await fiber)))))
    (is (equal '() (terminal-list-backends (terminals ctx))))))

;;; ---------------------------------------------------------------------------
;;; The sandbox-mode fence
;;; ---------------------------------------------------------------------------

(defun stub-session-for (backend)
  "Give BACKEND a stand-in session, so its spawn needs no live shell."
  (setf (recording-backend-session backend)
        (make-instance 'stub-session :motd "stub ready" :pid 7)))

(defun publish-probe-session (ctx owner)
  "Publish one probe session for OWNER and answer its registry id.

The fence reads the PTY registry's activity, so this is the smallest way to give an
owner a live persistent terminal."
  (terminal-register-backend (terminals ctx) (make-instance 'probe-backend :type "probe"))
  (terminal-session-snapshot-session-id
   (terminal-spawn (terminals ctx) owner (list :type "probe"))))

(test a-mode-change-is-refused-while-an-owner-has-a-terminal-open
  (let* ((ctx (boot-deployment :mode :read-only :workspace-root "/tmp"))
         (owner (make-agent ctx "agent"))
         (backend (backend-over ctx))
         (id (publish-probe-session ctx owner)))
    (ensure-sandbox-mode-fence backend owner)
    (is (signalled-with "cannot change sandbox mode from \"read-only\" to \"danger-full-access\""
                        (lambda () (set-sandbox-mode (agent-session owner)
                                                     :danger-full-access))))
    ;; Closing the session releases the owner, and the same change then applies.
    (terminal-kill (terminals ctx) owner id)
    (is (not (null (set-sandbox-mode (agent-session owner) :danger-full-access))))))

(test no-other-session-event-is-fenced
  (let* ((ctx (boot-deployment :mode :read-only :workspace-root "/tmp"))
         (owner (make-agent ctx "agent"))
         (backend (backend-over ctx)))
    (publish-probe-session ctx owner)
    (ensure-sandbox-mode-fence backend owner)
    ;; A mode event for a session that is not the owner's is not this owner's
    ;; business, and neither is another event type on the owner's own session.
    (is (not (null (set-sandbox-mode (session-create "someone-else") :danger-full-access))))
    (is (not (null (session-append (agent-session owner) :sandbox/mode
                                  (list :mode :read-only)))))))

(test a-mode-change-is-refused-for-the-owner-alone
  (let* ((ctx (boot-deployment :mode :read-only :workspace-root "/tmp"))
         (owner (make-agent ctx "agent"))
         (other (make-agent ctx "other"))
         (backend (backend-over ctx)))
    (publish-probe-session ctx owner)
    (ensure-sandbox-mode-fence backend owner)
    ;; Another owner's session may change its mode freely.
    (is (not (null (set-sandbox-mode (agent-session other) :workspace-write))))
    (is (signalled-with "cannot change sandbox mode"
                        (lambda () (set-sandbox-mode (agent-session owner)
                                                     :workspace-write))))))

(test an-owner-with-nothing-open-is-not-fenced
  (let* ((ctx (boot-deployment :mode :read-only :workspace-root "/tmp"))
         (owner (make-agent ctx "agent"))
         (backend (backend-over ctx)))
    (ensure-sandbox-mode-fence backend owner)
    (is (not (null (set-sandbox-mode (agent-session owner) :danger-full-access))))))
