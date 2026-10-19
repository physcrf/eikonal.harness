;;;; terminal.lisp --- the PTY-backed terminal primitive's contract
;;;;
;;;; Every case here starts a real terminal with a real shell, because the questions
;;;; this file answers are the ones no stub can: does the child get a controlling
;;;; terminal, does the window size reach it, does the shell's own lifecycle report
;;;; say `idle' at a prompt and `busy' while a command runs, does a signal reach a
;;;; running command's process group, and does termination leave nothing behind.
;;;;
;;;; The original has no separate spec for `terminal.ts': its terminal cases live in
;;;; `local.spec.ts' beside the plain-spawn ones, driven by a fake `ProcessInspector'
;;;; and a fake node-pty.  A fake inspector is exactly what this port cannot write —
;;;; its inspector reads `/proc' — so the cases are real instead, and the ones the
;;;; original states against node-pty's own options are stated against the kernel.
;;;;
;;;; HOME is pointed at a scratch directory in every launch: an interactive shell
;;;; writes a history file and reads an inputrc, and a test must not touch the real
;;;; one.

(in-package #:eikonal.harness.subprocess.subprocess-local/tests)

(in-suite subprocess-local-suite)

(defparameter +test-shell+ "/bin/bash"
  "The shell every terminal here runs; the activity integration needs Bash 4.4+.")

(defparameter +terminal-wait-seconds+ 10
  "How long a case waits for a terminal to reach the state it is asserting.")

(defun terminal-argv (&rest args)
  "ARGS as the vector a terminal spawn spec carries."
  (coerce args 'vector))

(defun terminal-spec (argv &key (shell-activity nil) (rows 24) (cols 80)
                                (grace-ms 2000) env cwd)
  "A terminal spawn spec for ARGV.

ENV is the caller's own environment overrides; HOME is always replaced with a fresh
scratch directory so an interactive shell has somewhere to write."
  (list :argv argv
        :cwd (or cwd (namestring (uiop:temporary-directory)))
        :env (append env (list (cons "HOME" (make-scratch-dir "dsh-terminal-home-"))
                               (cons "TERM" "xterm-256color")))
        :rows rows :cols cols
        :terminal-type "xterm-256color"
        :shell-activity shell-activity
        :grace-ms grace-ms))

(defun open-terminal (runtime &rest spec)
  "Spawn a terminal from SPEC and answer its handle."
  (subprocess-spawn-terminal runtime (apply #'terminal-spec spec)))

;;; ---------------------------------------------------------------------------
;;; Reading the terminal
;;; ---------------------------------------------------------------------------
;;; The output stream is binary, as the seam declares.  The assertions here are
;;; ASCII, so every octet is read as one character: a UTF-8 sequence would decode
;;; to different characters, and none of them is what a case looks for.

(defun drain-output (stream)
  "Everything STREAM has ready right now, as a string."
  (let ((octets '()))
    (loop while (listen stream)
          for byte = (read-byte stream nil nil)
          while byte
          do (push byte octets))
    (map 'string #'code-char (nreverse octets))))

(defun wait-for-output (stream fragment &optional (seconds +terminal-wait-seconds+))
  "Read STREAM until FRAGMENT appears, and answer (VALUES FOUND TEXT)."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second)))
        (text ""))
    (loop while (and (< (get-internal-real-time) deadline)
                     (not (search fragment text)))
          do (let ((chunk (drain-output stream)))
               (when (plusp (length chunk))
                 (setf text (concatenate 'string text chunk)))
               (sleep 0.02)))
    (values (and (search fragment text) t) text)))

(defun terminal-wait (predicate)
  "Wait out this file's budget for PREDICATE to answer non-NIL.

The suite's WAIT-UNTIL takes its bound as a keyword; every case here uses the one
budget, so it is named once instead of repeated at thirteen call sites."
  (wait-until predicate :seconds +terminal-wait-seconds+))

(defun terminal-session-members (handle)
  "The members of HANDLE's session other than the shell itself."
  (let ((snapshot (inspect-processes))
        (pid (subprocess-terminal-pid handle)))
    (remove-if (lambda (member) (eql (process-member-pid member) pid))
               (snapshot-session snapshot pid))))

(defun submit (handle command)
  "Write COMMAND to HANDLE and press Enter.

The carriage return is a character, not `\\r' in a string: a Lisp string has no
backslash escapes for it, so a string spelling `exit\\r' would reach the shell as
the letter r and never submit anything."
  (subprocess-terminal-write handle (concatenate 'string command (string #\Return))))

(defun shut-down (handle)
  "Ask HANDLE's shell to exit, and wait for its session's outcome.

`exit' is submitted more than once because a shell that was still setting up its
terminal may not have read the first one: what this waits for is the outcome, and a
write delivered before the shell was reading is nobody's error."
  (loop repeat 20
        until (eikonal.harness.subprocess.subprocess-local::%terminal-exited-p handle)
        do (submit handle "exit")
           (sleep 0.25))
  (subprocess-terminal-done handle))

(defun terminal-activity (handle)
  "HANDLE's current lifecycle state, as the seam's keyword."
  (getf (subprocess-terminal-inspect-activity handle) :state))

;;; ---------------------------------------------------------------------------
;;; The inspector
;;; ---------------------------------------------------------------------------

(test the-inspector-reads-this-process-and-its-session
  (let* ((pid (sb-posix:getpid))
         (snapshot (inspect-processes))
         (self (snapshot-member snapshot pid)))
    (is (process-snapshot-complete snapshot))
    (is (not (null self)))
    (is (= pid (process-member-pid self)))
    (is (= (sb-posix:getpgrp) (process-member-pgrp self)))
    (is (member pid (mapcar #'process-member-pid (snapshot-tree snapshot pid))))
    (is (plusp (length (snapshot-session snapshot pid))))
    (is (member-alive-p self))
    (is (snapshot-live-p snapshot self))
    ;; An identity is a pid together with its start time: the same pid with another
    ;; start time is a process this one is not.
    (let ((forged (eikonal.harness.subprocess.subprocess-local::%make-process-member
                   pid (cons pid (+ 1 (cdr (process-member-identity self))))
                   (process-member-ppid self) (process-member-pgrp self)
                   (process-member-session self) (process-member-tty-nr self)
                   (process-member-tpgid self) (process-member-state self))))
      (is (null (member-alive-p forged)))
      (is (null (snapshot-live-p snapshot forged))))))

(test a-non-positive-process-group-is-never-signalled
  ;; A group id of zero would address the caller's own group, so it is refused
  ;; rather than passed through.
  (is (null (signal-process-group 0 :sigterm)))
  (is (null (signal-process-group -1 :sigterm))))

;;; ---------------------------------------------------------------------------
;;; The shell's own account of itself
;;; ---------------------------------------------------------------------------

(test the-integration-is-prepared-only-for-a-bare-interactive-shell
  (let* ((home (list (cons "HOME" (namestring (uiop:temporary-directory)))))
         (bash (list :argv (terminal-argv +test-shell+ "-i")
                     :shell-activity t :env home))
         (activity (prepare-shell-activity bash home)))
    (is (not (null activity)))
    ;; The launch is told to read the integration's own rc file, and that file
    ;; holds both hooks and the private state path.
    (let ((rc (namestring (merge-pathnames
                           eikonal.harness.subprocess.subprocess-local::+shell-activity-bash-rc-file+
                           (shell-activity-directory activity)))))
      (is (equal (list +test-shell+ "--rcfile" rc "-i")
                 (coerce (shell-activity-argv activity) 'list)))
      (let ((text (uiop:read-file-string rc)))
        (is (search "__dsh_shell_idle" text))
        (is (search "PROMPT_COMMAND" text))
        (is (search "PS0" text))
        ;; Single-quoted: PS0 must hold the substitution as text so the shell runs
        ;; it per command.  Unquoted it runs once while the rc file is sourced, PS0
        ;; becomes the empty string, and the busy edge never fires.
        (is (search "PS0+='$(builtin printf" text))
        (is (search "trap -p" text))))
    ;; The zsh template's braces are single: FORMAT's directive character is `~', so
    ;; a doubled `{{' would land in `.zshenv' verbatim and make it invalid.
    (let ((lines (eikonal.harness.subprocess.subprocess-local::%zsh-env-lines "state" "guards" nil)))
      (is (member "  { builtin trap; zle -F; } >| guards" lines :test #'equal))
      (is (member "  elif [[ -s guards || -n ${(k)functions[(I)TRAP*]} ]]; then __dsh_shell_activity unknown"
                  lines :test #'equal)))
    (shell-activity-dispose activity)
    (is (null (probe-file (shell-activity-directory activity))))
    ;; Not asked for, not a bare interactive shell, or not a shell at all.
    (is (null (prepare-shell-activity (list :argv (terminal-argv +test-shell+ "-i")
                                            :shell-activity nil :env home)
                                      home)))
    (is (null (prepare-shell-activity (list :argv (terminal-argv +test-shell+ "-c" "ls")
                                            :shell-activity t :env home)
                                      home)))
    (is (null (prepare-shell-activity (list :argv (terminal-argv "/bin/cat" "-i")
                                            :shell-activity t :env home)
                                      home)))
    ;; A shell that asked for the integration but is not a known dialect is not
    ;; silently integrated either.
    (is (null (prepare-shell-activity (list :argv (terminal-argv "/bin/dash" "-i")
                                            :shell-activity t :env home)
                                      home)))))

(test the-activity-state-machine-reads-only-its-own-shell
  (let* ((directory (eikonal.harness.subprocess.subprocess-local::%shell-activity-directory))
         (state (merge-pathnames "state" directory))
         (activity (make-instance 'shell-activity
                                  :directory directory
                                  :argv (terminal-argv +test-shell+ "-i")
                                  :env '()))
         (pid (sb-posix:getpid)))
    (unwind-protect
         (progn
           (write-file (namestring state)
                       (format nil "~d:1:idle~%" pid))
           (is (eq :idle (getf (shell-activity-inspect activity pid) :state)))
           (let ((revision (getf (shell-activity-inspect activity pid) :revision)))
             (write-file (namestring state) (format nil "~d:2:busy~%" pid))
             (is (eq :busy (getf (shell-activity-inspect activity pid) :state)))
             (is (> (getf (shell-activity-inspect activity pid) :revision) revision)))
           ;; Another shell's record is not evidence about this one.
           (write-file (namestring state) (format nil "~d:3:idle~%" (1+ pid)))
           (is (eq :unknown (getf (shell-activity-inspect activity pid) :state)))
           ;; Nor is a record that is not a lifecycle line at all.
           (write-file (namestring state) "not a record")
           (is (eq :unknown (getf (shell-activity-inspect activity pid) :state)))
           ;; And input delivered after the shell reported a prompt invalidates
           ;; what it reported.
           (write-file (namestring state) (format nil "~d:4:idle~%" pid))
           (is (eq :idle (getf (shell-activity-inspect activity pid) :state)))
           (shell-activity-invalidate activity)
           (is (eq :unknown (getf (shell-activity-inspect activity pid) :state))))
      (shell-activity-dispose activity))))

;;; ---------------------------------------------------------------------------
;;; A real terminal
;;; ---------------------------------------------------------------------------

(test a-terminal-runs-a-command-and-reports-its-prompt
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime
                                 (terminal-argv +test-shell+ "-i")
                                 :shell-activity t)))
      (unwind-protect
           (let ((output (subprocess-terminal-output handle)))
             ;; The shell reaches its first prompt on its own, and says so.
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             ;; At that prompt the shell is its own foreground group, which is
             ;; what having a controlling terminal means.
             (let ((foreground (subprocess-terminal-inspect-foreground handle)))
               (is (eql (subprocess-terminal-pid handle)
                        (getf foreground :process-group-id))))
             (submit handle "echo hi-from-pty")
             (multiple-value-bind (found text)
                 (wait-for-output output "hi-from-pty")
               (is (not (null found)))
               ;; The command's own output is what a consumer reads; whether the
               ;; terminal echoes the input back is the terminal's business, not
               ;; the seam's, and this case does not assert it.
               (is (search "hi-from-pty" text)))
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle))))))
        (subprocess-terminal-terminate handle)))))

(test the-window-size-travels-to-the-shell
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime
                                 (terminal-argv +test-shell+ "-i")
                                 :shell-activity t
                                 :rows 24 :cols 100)))
      (unwind-protect
           (let ((output (subprocess-terminal-output handle)))
             ;; The activity integration is what says the shell is at a prompt and
             ;; therefore reading input; writing before that races the shell's own
             ;; terminal setup.
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             (submit handle "stty size")
             (multiple-value-bind (found text) (wait-for-output output "24 100")
               (is (not (null found)))
               (is (search "24 100" text)))
             ;; A resize reaches it too: `stty size' answers rows and then columns.
             (subprocess-terminal-resize handle 120 40)
             (submit handle "stty size")
             (multiple-value-bind (found text) (wait-for-output output "40 120")
               (is (not (null found)))
               (is (search "40 120" text))))
        (subprocess-terminal-terminate handle)))))

(test a-terminal-refuses-a-write-once-its-shell-has-exited
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i")
                                 :shell-activity t)))
      (unwind-protect
           (progn
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             (shut-down handle)
             (is (equal (list :exit-code 0 :signal nil)
                        (subprocess-terminal-done handle)))
             (is (signalled-with "terminal process has exited"
                                 (lambda () (submit handle "echo no"))))
             (is (signalled-with "terminal process has exited"
                                 (lambda () (subprocess-terminal-resize handle 80 24)))))
        (subprocess-terminal-terminate handle)))))

(test a-shell-that-exits-on-its-own-releases-its-terminal
  ;; A terminal launched without the activity integration is torn down as soon as
  ;; its shell ends, which is the original's `release'.
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i"))))
      (shut-down handle)
      (is (terminal-wait (lambda () (null (live-handles runtime))))))))

(test terminating-a-terminal-ends-a-background-survivor
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i")
                                 :shell-activity t)))
      (unwind-protect
           (let ((output (subprocess-terminal-output handle)))
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             ;; A command in the background of a job-control shell is its own
             ;; process in the same session; termination has to reach it.
             (submit handle "sleep 300 & echo background-ready")
             (multiple-value-bind (found text) (wait-for-output output "background-ready")
               (is (not (null found)))
               (is (search "background-ready" text)))
             (let ((survivors (terminal-wait (lambda ()
                                            (let ((members (terminal-session-members handle)))
                                              (and (plusp (length members)) members))))))
               (is (not (null survivors)))
               (subprocess-terminal-terminate handle)
               (is (null (remove-if-not #'member-alive-p survivors)))
               (is (eq :idle (terminal-activity handle)))))
        (subprocess-terminal-terminate handle)))))

(test signalling-the-foreground-group-reaches-a-running-command
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i")
                                 :shell-activity t)))
      (unwind-protect
           (progn
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             (submit handle "sleep 300")
             ;; The shell hands the terminal to the foreground command, so the
             ;; foreground group is the command's, not the shell's.
             (let ((foreground (terminal-wait
                                (lambda ()
                                  (let ((observed (subprocess-terminal-inspect-foreground handle)))
                                    (when (and observed
                                               (/= (getf observed :process-group-id)
                                                   (subprocess-terminal-pid handle)))
                                      observed))))))
               (is (not (null foreground)))
               (is (eql (getf foreground :process-group-id)
                        (subprocess-terminal-signal-foreground handle :sigint))))
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle))))))
        (subprocess-terminal-terminate handle)))))

(test a-sigkill-aimed-at-the-shell-itself-is-refused
  (with-runtime (runtime)
    (let ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i")
                                 :shell-activity t)))
      (unwind-protect
           (progn
             (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
             ;; At a prompt the shell is the foreground group, and SIGKILL there
             ;; would end the shell without ending the session the handle owns.
             (is (signalled-with
                  "refusing to SIGKILL the terminal shell"
                  (lambda () (subprocess-terminal-signal-foreground handle :sigkill)))))
        (subprocess-terminal-terminate handle)))))

(test a-terminal-argv-without-a-program-is-refused
  (with-runtime (runtime)
    (is (eq :terminal-argv
            (subprocess-local-error-code
             (signaled-condition
              (lambda ()
                (subprocess-spawn-terminal runtime (terminal-spec (vector))))))))
    (is (eq :terminal-argv
            (subprocess-local-error-code
             (signaled-condition
              (lambda ()
                (subprocess-spawn-terminal runtime (terminal-spec (vector ""))))))))))

(test an-aborted-signal-refuses-the-launch-before-the-terminal-is-started
  (with-runtime (runtime)
    (let ((signal (make-abort-signal))
          (reason (make-condition 'simple-error :format-control "cancelled before launch")))
      (abort-signal-abort signal reason)
      ;; The launch answers the signal's own reason, and it does so before the
      ;; program is resolved or a pty is allocated, which is what the seam's
      ;; "has already waited" reading of a cancellation means.
      (is (eq reason
              (signaled-condition
               (lambda ()
                 (subprocess-spawn-terminal
                  runtime
                  (append (terminal-spec (terminal-argv +test-shell+ "-i"))
                          (list :signal signal))))))))))

(test disposing-the-service-terminates-live-terminals
  (multiple-value-bind (runtime fiber) (load-runtime)
    (let* ((handle (open-terminal runtime (terminal-argv +test-shell+ "-i")
                                  :shell-activity t))
           (output (subprocess-terminal-output handle)))
      (is (terminal-wait (lambda () (eq :idle (terminal-activity handle)))))
      (submit handle "sleep 300 & echo before-disposal")
      (multiple-value-bind (found ignored) (wait-for-output output "before-disposal")
        (declare (ignore ignored))
        (is (not (null found))))
      (let ((survivors (terminal-wait (lambda ()
                                     (let ((members (terminal-session-members handle)))
                                       (and (plusp (length members)) members))))))
        (is (not (null survivors)))
        (cordis:fiber-dispose fiber)
        (is (null (remove-if-not #'member-alive-p survivors)))
        (is (null (live-handles runtime)))))))
