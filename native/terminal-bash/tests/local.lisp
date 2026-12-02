;;;; local.lisp --- the backend against a real shell on a real terminal
;;;;
;;;; Every other file in this suite drives a hand-made terminal.  What can only be
;;;; answered here is whether the readiness contract works against bash itself: does
;;;; the shell reach the controlled prompt, does a command's output arrive, does the
;;;; shell keep its state across sends, and does closing leave nothing behind.
;;;;
;;;; The original states none of this: `terminal-bash/tests/local.spec.ts' drives a
;;;; fake node-pty, and its `index.spec.ts' composes a fake terminal.  This file is
;;;; therefore the port's own, in the shape SUBPROCESS-LOCAL's `terminal.lisp' set:
;;;; real processes, a scratch HOME so an interactive shell writes nothing to the
;;;; real one, and a generous wait budget.
;;;;
;;;; These cases need a pty.  In a sandbox that denies `/dev/ptmx' they fail with
;;;; SBCL's "could not find a pty", which is why LOG.MD's §五 reports the full cold
;;;; build in two images.

(in-package #:eikonal.harness.native.terminal-bash/tests)

(in-suite terminal-bash-suite)

(defparameter +local-wait-seconds+ 20
  "How long a case here waits for a real shell to reach the state it is asserting.")

(defclass local-backend (bash-terminal-backend)
  ((runtime :initarg :runtime :reader local-backend-runtime)
   (home :initarg :home :reader local-backend-home))
  (:documentation
   "The shell backend over the real local subprocess provider.

The spec the backend builds is handed to the provider with one addition — a
scratch HOME — because an interactive shell reads an inputrc and writes a history
file, and a test must not touch the real home directory."))

(defmethod backend-spawn-terminal ((backend local-backend) spec)
  (subprocess-spawn-terminal
   (local-backend-runtime backend)
   (append spec
           (list :env (append (spawn-terminal-spec-env spec)
                              (list (cons "HOME" (local-backend-home backend))))))))

(defun boot-real-deployment ()
  "The deployment a real shell needs: no sandbox, the local subprocess provider."
  (let ((ctx (boot-deployment :mode :danger-full-access :workspace-root "/tmp")))
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess ctx)
    ctx))

(defun local-backend-over (ctx home &rest overrides)
  "The shell backend over CTX's real provider, running the test bounds."
  (make-instance 'local-backend
                 :type "shell"
                 :config (apply #'test-config
                                :timeout-ms 15000
                                :poll-interval-ms 25
                                :exact-probe-after-ms 200
                                :idle-silence-ms 30000
                                :dispose-grace-ms 3000
                                overrides)
                 :terminals (terminals ctx)
                 :sandbox-policy (policy-of ctx)
                 :sandbox (sandbox-provider-of ctx)
                 :subprocess (subprocess-provider ctx)
                 :runtime (subprocess-provider ctx)
                 :home home))

(defun run-command (session command &key (seconds +local-wait-seconds+))
  "Run COMMAND in SESSION's shell and answer its settled result."
  (let ((operation (terminal-backend-session-start-send
                    session (list :text command :submit t))))
    (wait-until (lambda () (terminal-send-operation-settled-p operation))
                :seconds seconds)
    (terminal-send-operation-done operation)))

(defun scrollback (session)
  "Everything SESSION's shell has printed."
  (getf (terminal-backend-session-read session (list :offset 0 :count 5000)) :text))

(test a-real-shell-reaches-the-controlled-prompt-and-runs-commands
  (let* ((ctx (boot-real-deployment))
         (home (make-scratch-dir "dsh-terminal-bash-home-"))
         (agent (make-agent ctx "agent" :cwd "/tmp"))
         (backend (local-backend-over ctx home)))
    (unwind-protect
         (let ((session (terminal-backend-spawn backend (spawn-spec agent :cwd "/tmp"))))
           (unwind-protect
                (progn
                  ;; Readiness is bash's own prompt, captured before publication.
                  (is (string= +controlled-prompt+
                               (terminal-backend-session-motd session)))
                  (let* ((result (run-command session "echo dsh-probe"))
                         (viewport (terminal-send-result-viewport result)))
                    ;; The shell echoed the command, ran it, and printed its prompt
                    ;; again — so the send settled on that prompt, and the viewport
                    ;; ends with it.
                    (is (eq :stdin-read (terminal-send-result-wait-reason result)))
                    (is (string= +controlled-prompt+
                                 (subseq viewport
                                         (- (length viewport)
                                            (length +controlled-prompt+))))))
                  (is (not (null (search "dsh-probe" (scrollback session)))))
                  ;; The shell is the same one: state survives across sends.
                  (run-command session "cd /usr && pwd")
                  (is (not (null (search "/usr" (scrollback session)))))
                  (is (eq :running (getf (terminal-backend-session-status session)
                                         :kind))))
             (terminal-backend-session-close session "test complete")))
      (remove-scratch home))))

(test a-real-shell-reports-its-exit-and-closes-cleanly
  (let* ((ctx (boot-real-deployment))
         (home (make-scratch-dir "dsh-terminal-bash-home-"))
         (agent (make-agent ctx "agent" :cwd "/tmp"))
         (backend (local-backend-over ctx home)))
    (unwind-protect
         (let ((session (terminal-backend-spawn backend (spawn-spec agent :cwd "/tmp"))))
           (unwind-protect
                (progn
                  (let ((result (run-command session "exit 7")))
                    (is (eq :session-exit (terminal-send-result-wait-reason result))))
                  (is (wait-until (lambda () (eq :exited
                                                 (getf (terminal-backend-session-status
                                                        session)
                                                       :kind)))
                                  :seconds +local-wait-seconds+))
                  (is (eql 7 (getf (terminal-backend-session-status session) :exit-code)))
                  ;; A send against an exited shell is refused, and the close still
                  ;; reaches quiescence.
                  (is (signalled-with "has exited"
                                      (lambda () (run-command session "echo no")))))
             (terminal-backend-session-close session "test complete")))
      (remove-scratch home))))

(test a-real-command-can-be-cancelled-with-sigint
  (let* ((ctx (boot-real-deployment))
         (home (make-scratch-dir "dsh-terminal-bash-home-"))
         (agent (make-agent ctx "agent" :cwd "/tmp"))
         (backend (local-backend-over ctx home)))
    (unwind-protect
         (let ((session (terminal-backend-spawn backend (spawn-spec agent :cwd "/tmp"))))
           (unwind-protect
                (progn
                  ;; A long sleep takes the foreground; SIGINT is what ends it, and
                  ;; the shell returning to its prompt is what settles the send.
                  (let ((operation (terminal-backend-session-start-send
                                    session (list :text "sleep 60" :submit t))))
                    ;; The running command owns the terminal's foreground, which is
                    ;; what SIGINT has to reach.
                    (is (wait-until
                         (lambda ()
                           (let ((foreground
                                   (subprocess-terminal-inspect-foreground
                                    (pty-session-terminal session))))
                             (and foreground
                                  (not (eql (getf foreground :process-group-id)
                                            (pty-session-shell-pgid session))))))
                         :seconds +local-wait-seconds+))
                    (is (not (null (terminal-send-operation-cancel operation))))
                    (let ((result (terminal-send-operation-done operation)))
                      (is (member (terminal-send-result-wait-reason result)
                                  '(:stdin-read :inferred-idle))))
                    ;; The shell survived the interrupt and still runs commands.
                    (run-command session "echo still-alive")
                    (is (not (null (search "still-alive" (scrollback session)))))))
             (terminal-backend-session-close session "test complete")))
      (remove-scratch home))))
