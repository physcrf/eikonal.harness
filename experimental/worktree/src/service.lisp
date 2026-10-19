;;;; service.lisp --- bounded Git commands under the calling Session's policy
;;;;
;;;; Port of the `runCommand' half of `packages/experimental/worktree/src/process.ts'.
;;;; The checkout orchestration in `index.ts' still waits on the working-directory
;;;; and filesystem seams; this module is what it will call for every Git command.
;;;;
;;;; Differences from the original:
;;;;   The seams are passed explicitly
;;;;     `ctx.subprocess', `ctx.sandbox', and the resolved policy are arguments of
;;;;     one plist, `SERVICES', so the module does not decide where a service
;;;;     lives.  The original reaches them through the context.
;;;;   The deadline is EIKONAL.HARNESS.UTIL.TIMEOUT's
;;;;     `deadline(signal, timeoutMs, "WORKTREE_TIMEOUT")' is MAKE-DEADLINE (which
;;;;     takes seconds) plus DEADLINE-SIGNAL; the fused signal is what the spawn
;;;;     and the confinement receive.
;;;;   Collected output is read once from offset zero
;;;;     `captured.stdout.readFrom(0)' is SUBPROCESS-OUTPUT-READER-READ-FROM on the
;;;;     collect-mode readers.

(in-package #:eikonal.harness.experimental.worktree)

(defparameter +worktrees-service-name+ 'worktrees
  "The service name the worktree runtime registers under.

A symbol interned in this package, so the tool layer imports it rather than
spelling a name of its own.")

(defclass worktree-service ()
  ()
  (:documentation
   "The worktree runtime a model tool calls.

Subclasses implement WORKTREE-SERVICE-CREATE; the class exists so a tool can
depend on the capability without knowing how the service obtains its seams."))

(defgeneric worktree-service-create (service agent request &key signal)
  (:documentation
   "Create a fresh branch and checkout for AGENT, then enter it.

REQUEST is the tool's argument plist.  Answers the created checkout record:
`(:PATH … :BRANCH … :BASE-COMMIT … :REPOSITORY-ROOT …)'.")
  (:method ((service worktree-service) agent request &key signal)
    (declare (ignore agent request signal))
    (error "the worktree service does not implement create()")))

(defstruct (process-config
            (:constructor make-process-config
                (&key (timeout-ms 60000) (grace-ms 3000) (max-output-bytes 65536))))
  "Resolved process resource limits owned by the worktree service."
  (timeout-ms 60000 :read-only t)
  (grace-ms 3000 :read-only t)
  (max-output-bytes 65536 :read-only t))

(defun %throw-if-aborted (signal)
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason)))))

(defun %collected-text (reader)
  "The read text and lossiness of one collect-mode READER, from offset zero."
  (let ((read (subprocess-output-reader-read-from reader 0)))
    (values (getf read :text) (getf read :lossy))))

(defun %wrapped-argv (services policy argv signal)
  "ARGV with the executable resolved and, unless the policy is unrestricted, confined."
  (let* ((subprocess (getf services :subprocess))
         (sandbox (getf services :sandbox))
         (program (subprocess-resolve-executable subprocess (aref argv 0) nil signal))
         (command (coerce (cons program (coerce (subseq argv 1) 'list)) 'vector)))
    (%throw-if-aborted signal)
    (if (eq (getf policy :mode) :danger-full-access)
        command
        (getf (sandbox-confine sandbox command policy signal) :argv))))

(defun %spawn (services config cwd wrapped signal env)
  (subprocess-spawn
   (getf services :subprocess)
   (list :argv wrapped
         :cwd cwd
         :env (worktree-command-environment env)
         :signal signal
         :grace-ms (process-config-grace-ms config)
         :stdio (list :stdin :ignore
                      :stdout (list :max-bytes (process-config-max-output-bytes config))
                      :stderr (list :max-bytes (process-config-max-output-bytes config))))))

(defun %settle (handle allowed-exit-codes signal)
  "Wait for HANDLE, check its outcome and output, and answer `(:STDOUT … :EXIT-CODE …)'."
  (unwind-protect
       (let* ((outcome (subprocess-handle-done handle))
              (collected (subprocess-handle-collected handle))
              (stdout-reader (subprocess-collected-stdout collected))
              (stderr-reader (subprocess-collected-stderr collected)))
         (%throw-if-aborted signal)
         (unless (and stdout-reader stderr-reader)
           (error "worktree: the spawn spec did not collect both streams"))
         (multiple-value-bind (stderr stderr-lossy) (%collected-text stderr-reader)
           (declare (ignore stderr-lossy))
           (let ((exit-code (getf outcome :exit-code)))
             (when (or (null exit-code) (not (member exit-code allowed-exit-codes)))
               (error "~a" (worktree-command-failure outcome stderr)))
             (multiple-value-bind (stdout lossy) (%collected-text stdout-reader)
               (when lossy
                 (error "worktree command output exceeds maxOutputBytes"))
               (list :stdout stdout :exit-code exit-code)))))
    (subprocess-handle-terminate handle)
    (subprocess-handle-wait-for-exit handle)))

(defun run-command (services config policy cwd argv
                    &key signal (allowed-exit-codes '(0)) env)
  "Run ARGV without a shell and answer `(:STDOUT … :EXIT-CODE …)'.

SERVICES is `(:SUBPROCESS RUNTIME :SANDBOX PROVIDER)'.  CONFIG is the resolved
PROCESS-CONFIG, POLICY the calling Session's resolved sandbox policy (unchanged),
CWD the canonical working directory, and ENV the command-local overrides applied
after the Git selector removal.  SIGNAL is the operation's cancellation.

A command that dies by signal or exits outside ALLOWED-EXIT-CODES signals a
refusal carrying the stderr; output past MAX-OUTPUT-BYTES also refuses, because a
worktree decision cannot be made on a truncated answer."
  (let ((deadline (make-deadline signal
                                 (/ (process-config-timeout-ms config) 1000)
                                 "WORKTREE_TIMEOUT")))
    (unwind-protect
         (let ((fused (deadline-signal deadline)))
           (%throw-if-aborted fused)
           (let ((wrapped (%wrapped-argv services policy argv fused)))
             (%throw-if-aborted fused)
             (%settle (%spawn services config cwd wrapped fused env)
                      allowed-exit-codes fused)))
      (deadline-dispose deadline))))

