;;;; index.lisp --- the sandbox-consuming bash executor
;;;;
;;;; Port of `packages/shell/bash-sandbox/src/index.ts'.
;;;;
;;;; Registers as the `shell' service in place of the local executor and requires a
;;;; sandbox provider plus a sandbox-policy service.  Tool calls pass the calling
;;;; session's resolved policy; direct calls fall back to the deployment policy.
;;;; `result.sandbox' reports the mode and enforcement actually used.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The class is a plain native service, not a framework service
;;;;     upstream's `defservice sandbox-bash-executor (local-bash-executor)' becomes an
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE:DEFINE-SERVICE class.  The source extended
;;;;     the local executor and inherited its CONFIG schema, resolution, spawn
;;;;     mechanics, and process handle; a native service may not inherit that
;;;;     Cordis class, so this module carries the mechanics itself (see CONFIG.LISP,
;;;;     PROCESS.LISP, and the helper section below) and implements the native shell
;;;;     seam's generics directly.  The composition provides the instance under
;;;;     EIKONAL.HARNESS.NATIVE.SHELL:+SHELL-SERVICE-NAME+ through the compat
;;;;     row's `:provide' alist, the counterpart of the inherited base class
;;;;     pinning its service name.
;;;;   The dependencies are constructor arguments
;;;;     `ctx.subprocess', `ctx.sandbox', and `ctx.sandboxPolicy' were resolved
;;;;     from the service's context; they arrive as `:SUBPROCESS', `:SANDBOX', and
;;;;     `:SANDBOX-POLICY' instead, and the row's configuration as `:CONFIGURATION'.
;;;;     ;;;;   Configuration is the source's schema, read once at construction
;;;;     `static override Config' is inherited verbatim upstream.  A native service
;;;;     takes the same validator as a constructor argument and resolves it before
;;;;     the first command; the schema itself is the local executor's, re-declared
;;;;     in CONFIG.LISP because the class cannot inherit it.
;;;;   Preparation is synchronous, so `runArgv''s prepare callback is gone
;;;;     The original hands `runArgv' a callback that runs confinement under the
;;;;     same deadline.  A Common Lisp call cannot be interleaved, so this executor
;;;;     confines first and hands the resulting argv to BASH-SANDBOX-RUN-ARGV; the
;;;;     deadline then covers native execution alone.
;;;;   A caught spawn failure is a condition, translated for the seam's classifier
;;;;     `isRunnerSpawnFailure(error, argv[0], workdir)' reads a Node error object.
;;;;     The port's local provider signals SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR for
;;;;     a missing or unexecutable runner, so %RUNNER-SPAWN-FAILURE-P rebuilds the
;;;;     `(:code :path :syscall)' shape that classifier reads and forwards to it.
;;;;   A confined argv and a sandbox fact are plists
;;;;     `ConfinedArgv' and `ShellSandboxInfo' carry plain data, so their members
;;;;     are read from the plists the sandbox seam and this module produce.
;;;;   A process fact table is a hash keyed by the handle
;;;;     `processFacts' is a `Map<ShellProcess, …>'; an EQ hash table is the same
;;;;     statement, and its emptiness after settlement is the accounting a case
;;;;     observes.

(in-package #:eikonal.harness.native.bash-sandbox)

;;; ---------------------------------------------------------------------------
;;; The executor
;;; ---------------------------------------------------------------------------

(define-service sandbox-bash-executor
    (:requires
     (list eikonal.harness.native.subprocess:+subprocess-service-name+
           eikonal.harness.native.sandbox:+sandbox-service-name+
           eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :documentation
     "Sandbox-consuming bash executor, provided to the surrounding tree as `shell'.

It wraps the exact local bash argv through SANDBOX-CONFINE and reports the selected
mode, enforcement, and denial facts.  MODE is the configured default mode — the
capability fact the tool layer reads — while each execution carries its own resolved
per-call policy.  PROCESS-FACTS retains each confined background process's wrap
facts until it settles, because providers may vary enforcement and diagnostic
dialect between overlapping calls.

SUBPROCESS is the subprocess provider to spawn through, SANDBOX the provider to
confine through, and SANDBOX-POLICY the service whose deployment default and
resolver fill in a direct call's policy.  CONFIGURATION is the row's own settings
plist, resolved once by RESOLVE-CONFIGURATION.  All four are constructor arguments;
nothing here reads a service from a context.")
  ((subprocess :initarg :subprocess :reader bash-sandbox-executor-subprocess)
   (sandbox :initarg :sandbox :reader bash-sandbox-executor-sandbox)
   (policy :initarg :sandbox-policy :reader bash-sandbox-executor-policy)
   (configuration :initarg :configuration :initform nil
                  :reader bash-sandbox-executor-configuration)
   (resolved-configuration :initform nil
                           :accessor bash-sandbox-executor-resolved-configuration)
   (mode :initform nil :accessor bash-sandbox-executor-mode)
   (process-facts :initform (make-hash-table :test #'eq)
                  :accessor bash-sandbox-process-facts)))

(defun sandbox-provider-of (executor)
  "The `sandbox' provider EXECUTOR confines through."
  (bash-sandbox-executor-sandbox executor))

(defun sandbox-policy-of (executor)
  "The `sandbox-policy' service EXECUTOR resolves its default through."
  (bash-sandbox-executor-policy executor))

(defmethod initialize-instance :after ((executor sandbox-bash-executor)
                                       &key &allow-other-keys)
  "Validate the configuration and record the capability default mode.

The configuration is resolved before the first command, so an unusable row fails
the construction rather than the first execution.  MODE is read from the injected
policy service, exactly as the source read `ctx.sandboxPolicy.defaultMode'."
  (setf (bash-sandbox-executor-resolved-configuration executor)
        (resolve-configuration (bash-sandbox-executor-configuration executor))
        (bash-sandbox-executor-mode executor)
        (sandbox-policy-default-mode (sandbox-policy-of executor)))
  nil)

(defmethod activate ((executor sandbox-bash-executor))
  "Reset the per-process fact table a reload may have left behind."
  (setf (bash-sandbox-process-facts executor) (make-hash-table :test #'eq))
  executor)

(defmethod deactivate ((executor sandbox-bash-executor))
  "Release nothing: the subprocess provider owns every spawned range.

The source's executor owned no disposer either.  A background process stays managed
by the subprocess service, which terminates and joins it when the composition tears
down; this service only withdraws its own key through the native host."
  (declare (ignore executor))
  (values))

(defmethod shell-sandbox-mode ((executor sandbox-bash-executor))
  "The configured default mode — the capability fact the tool layer reads."
  (bash-sandbox-executor-mode executor))

;;; ---------------------------------------------------------------------------
;;; Spawning
;;; ---------------------------------------------------------------------------

(defun bash-sandbox-current-directory ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun merge-env (&rest layers)
  "LAYERS merged into one alist, later layers winning a repeated name.

The counterpart of `{ ...a, ...b, ...c }': a name stated twice keeps the last
value, and the order of first appearance is preserved for the names that stay."
  (let ((result '()))
    (dolist (layer layers)
      (dolist (pair layer)
        (let ((cell (assoc (car pair) result :test #'string=)))
          (if cell
              (setf (cdr cell) (cdr pair))
              (push (cons (car pair) (cdr pair)) result)))))
    (nreverse result)))

(defun bash-sandbox-spawn-spec (executor spec argv stdout-max-bytes signal)
  "Map SPEC and explicit ARGV onto a fully-specified subprocess spawn.

The three env layers merge so the trusted `dshEnv' snapshot beats both the caller's
env and the terminal overrides; the subprocess service applies its ambient scrub
first, then merges this whole map."
  (let ((config (bash-sandbox-executor-resolved-configuration executor)))
    (list :argv argv
          :cwd (shell-exec-spec-workdir spec)
          :stdio (list :stdin (if (member :stdin spec)
                                  (list :data (shell-exec-spec-stdin spec))
                                  :ignore)
                       :stdout (list :max-bytes stdout-max-bytes
                                     :spill (list :max-bytes
                                                  (getf config :max-spill-bytes)))
                       :stderr (list :max-bytes (getf config :max-output-bytes)
                                     :spill (list :max-bytes
                                                  (getf config :max-spill-bytes))))
          :grace-ms (getf config :grace-ms)
          :signal signal
          :env (merge-env +env-overrides+
                          (shell-exec-spec-env spec)
                          (shell-exec-spec-dsh-env spec)))))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, or answer NIL.

The original's `signal.throwIfAborted()'.  A signal that carried no reason still
has to become a condition, so its rendering is signalled in that case."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason)))))

(defun final-output (reader)
  "Project a settled collect-mode reader into the final collected-output shape.

The reader is read from offset zero, so the answer is the whole retained stream and
`truncated' is exactly the reader's `lossy'.  A spill path appears only when one
exists."
  (let ((read (subprocess-output-reader-read-from reader 0)))
    (append (list :text (getf read :text)
                  :truncated (getf read :lossy))
            (let ((spill (getf read :spill-path)))
              (when spill (list :spill-path spill))))))

(defun bash-sandbox-collected (handle)
  "The collect-mode readers HANDLE was requested with, as `(STDOUT . STDERR)'."
  (let* ((collected (subprocess-handle-collected handle))
         (stdout (subprocess-collected-stdout collected))
         (stderr (subprocess-collected-stderr collected)))
    ;; The collect dispositions expose both readers by the seam contract; this is
    ;; defensive.
    (unless (and stdout stderr)
      (error 'dropped-collect-stream-error))
    (cons stdout stderr)))

;;; ---------------------------------------------------------------------------
;;; Resolving a request
;;; ---------------------------------------------------------------------------

(defmethod shell-resolve ((executor sandbox-bash-executor) request)
  "Fill WORKDIR and TIMEOUT-MS from the config, cap the timeout, then stamp a policy.

WORKDIR is the request's, else the config's `cwd', else the working directory;
TIMEOUT-MS is the request's, else the config's `timeoutMs', capped at
`maxTimeoutMs'; STDOUT-MAX-BYTES is the request's, else `maxOutputBytes'.  The
optional signal, stdin, env, and dsh-env members are carried through verbatim.

A tool call supplies the calling session's resolved mode and root; a lower-level
caller falls back to the deployment policy.  The policy is stamped after the local
members so every execution passes one fully specified policy to the wrap."
  (let* ((config (bash-sandbox-executor-resolved-configuration executor))
         (timeout-ms (clamp-timeout (shell-exec-request-timeout-ms request)
                                    (getf config :timeout-ms)
                                    (getf config :max-timeout-ms)
                                    "bash-local: request.timeoutMs"))
         (stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request)
                               (getf config :max-output-bytes))))
    (assert-positive-finite "request.stdoutMaxBytes" stdout-max-bytes)
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request)
                               (getf config :cwd)
                               (bash-sandbox-current-directory))
                  :timeout-ms timeout-ms
                  :stdout-max-bytes stdout-max-bytes)
            (when (shell-exec-request-signal request)
              (list :signal (shell-exec-request-signal request)))
            (when (member :stdin request)
              (list :stdin (shell-exec-request-stdin request)))
            (when (member :env request)
              (list :env (shell-exec-request-env request)))
            (when (member :dsh-env request)
              (list :dsh-env (shell-exec-request-dsh-env request)))
            (list :sandbox-policy
                  (or (shell-exec-request-sandbox-policy request)
                      (sandbox-policy-resolve (sandbox-policy-of executor)))))))

;;; ---------------------------------------------------------------------------
;;; Foreground execution
;;; ---------------------------------------------------------------------------

(defun bash-sandbox-run-argv (executor spec argv)
  "Run ARGV under SPEC's foreground lifecycle, and answer the result.

Order matters here, as upstream: a preparation context is closed, then the process
runs on the fused deadline signal.  No timeout applies after the fact; the result
reports the effective timeout, and classifies the FIRST cause to cut the command
short — the executor's own timeout, the caller's cancellation, or neither.

SHELL-RUN's `bash -c' argv is the base case; a confined execution passes the
provider's returned argv."
  (%throw-if-aborted (shell-exec-spec-signal spec))
  (let ((deadline (make-deadline (shell-exec-spec-signal spec)
                                 (/ (shell-exec-spec-timeout-ms spec) 1000)
                                 "BASH_TIMEOUT")))
    (unwind-protect
         (let* ((fused (deadline-signal deadline))
                (handle (subprocess-spawn
                         (bash-sandbox-executor-subprocess executor)
                         (bash-sandbox-spawn-spec executor spec argv
                                                  (shell-exec-spec-stdout-max-bytes spec)
                                                  fused)))
                (outcome (subprocess-handle-done handle))
                (collected (bash-sandbox-collected handle))
                ;; Only this executor's timeout reason counts as timedOut; an outer
                ;; deadline counts as an abort.
                (timed-out (and (timeout-of fused "BASH_TIMEOUT") t))
                (aborted (and (not timed-out) (abort-signal-aborted-p fused))))
           (list :exit-code (getf outcome :exit-code)
                 :signal (getf outcome :signal)
                 :timed-out timed-out
                 :aborted aborted
                 :timeout-ms (shell-exec-spec-timeout-ms spec)
                 :stdout (final-output (car collected))
                 :stderr (final-output (cdr collected))))
      (deadline-dispose deadline))))

;;; ---------------------------------------------------------------------------
;;; Background execution
;;; ---------------------------------------------------------------------------

(defun bash-sandbox-start-argv (executor spec argv)
  "Start ARGV under SPEC's background lifecycle, and answer the live handle.

Background runs ignore the timeout: a caller stops them through the handle's kill or
SPEC's signal.  A provider refusal propagates unchanged; a published handle stays
managed by the subprocess service, so it survives an executor-only reload and dies
with the service."
  ;; Background runs ignore timeoutMs; callers stop them through kill() or spec.signal.
  (%throw-if-aborted (shell-exec-spec-signal spec))
  (let* ((config (bash-sandbox-executor-resolved-configuration executor))
         (handle (subprocess-spawn
                  (bash-sandbox-executor-subprocess executor)
                  (bash-sandbox-spawn-spec executor spec argv
                                           (getf config :max-output-bytes)
                                           (shell-exec-spec-signal spec)))))
    (make-bash-sandbox-process executor spec handle)))

;;; ---------------------------------------------------------------------------
;;; The wrap and its classification
;;; ---------------------------------------------------------------------------

(defun confined-policy (policy mode)
  "POLICY with MODE stamped, carrying its root, extra roots, and session id through.

A member the resolved policy does not carry stays absent here too, so a deployment
with no extra writable roots produces exactly the plist it always did."
  (append (list :mode mode :workspace-root (getf policy :workspace-root))
          (when (member :extra-roots policy)
            (list :extra-roots (getf policy :extra-roots)))
          (when (member :session-id policy)
            (list :session-id (getf policy :session-id)))))

(defun %spawn-failure-plist (condition runner-program)
  "The sandbox seam's spawn-failure shape for CONDITION, or NIL.

A missing or unexecutable runner is SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR here,
where upstream carries a Node `error.code === 'ENOENT''; the rebuilt plist names
RUNNER-PROGRAM as the failed path so IS-RUNNER-SPAWN-FAILURE can attribute it."
  (when (typep condition 'subprocess-executable-not-found-error)
    (let ((command (or (subprocess-executable-not-found-error-command condition)
                       runner-program)))
      (list :code "ENOENT"
            :path command
            :syscall (concatenate 'string "spawn " command)))))

(defun %runner-spawn-failure-p (condition runner-program workdir)
  "Whether CONDITION is runner-executable evidence for RUNNER-PROGRAM."
  (is-runner-spawn-failure (%spawn-failure-plist condition runner-program)
                            runner-program workdir))

(defmethod shell-run ((executor sandbox-bash-executor) spec)
  "Run SPEC under its resolved sandbox policy.

`danger-full-access' bypasses the provider entirely — the grant, not a probe, is
the authority there.  Every other mode confines `bash -c COMMAND' first; a runner
failure outranks denial because the command did not run."
  (let* ((policy (shell-exec-spec-sandbox-policy spec))
         (mode (getf policy :mode)))
    (if (eq mode :danger-full-access)
        (append (bash-sandbox-run-argv
                 executor spec (vector "bash" "-c" (shell-exec-spec-command spec)))
                (list :sandbox (list :mode mode :denied nil)))
        (let* ((confined (sandbox-confine
                          (sandbox-provider-of executor)
                          (vector "bash" "-c" (shell-exec-spec-command spec))
                          (confined-policy policy mode)
                          (shell-exec-spec-signal spec)))
               (result (handler-case
                           (bash-sandbox-run-argv executor spec (getf confined :argv))
                         (error (condition)
                           (when (and (shell-exec-spec-signal spec)
                                      (abort-signal-aborted-p (shell-exec-spec-signal spec)))
                             (%throw-if-aborted (shell-exec-spec-signal spec)))
                           (if (%runner-spawn-failure-p
                                condition (aref (getf confined :argv) 0)
                                (shell-exec-spec-workdir spec))
                               (error (make-sandbox-unavailable-error
                                       mode (princ-to-string condition)))
                               (error condition))))))
          ;; Runner failure outranks denial because the command did not run.  Carry
          ;; the matched fatal line, not an informational line that preceded it.
          (let ((runner-failure (classify-runner-failure
                                 (shell-run-result-exit-code result)
                                 (collected-output-text (shell-run-result-stderr result))
                                 (getf confined :runner-failure-rules))))
            (when runner-failure
              (error (make-sandbox-unavailable-error mode (getf runner-failure :detail)))))
          ;; The fact rides beside the local result, which carries none.
          (append result
                  (list :sandbox
                        (list :mode mode
                              :denied (classify-denial result
                                                       (getf confined :denial-signatures))
                              :enforcement (getf confined :enforcement))))))))

(defmethod shell-start ((executor sandbox-bash-executor) spec)
  "Publish a live background handle for SPEC under its resolved sandbox policy.

Full-access processes have no facts; a confined process's wrap facts are retained
against the handle until it settles."
  (let* ((policy (shell-exec-spec-sandbox-policy spec))
         (mode (getf policy :mode)))
    (if (eq mode :danger-full-access)
        (bash-sandbox-start-argv
         executor spec (vector "bash" "-c" (shell-exec-spec-command spec)))
        (let ((confined (sandbox-confine
                         (sandbox-provider-of executor)
                         (vector "bash" "-c" (shell-exec-spec-command spec))
                         (confined-policy policy mode)
                         (shell-exec-spec-signal spec))))
          (%throw-if-aborted (shell-exec-spec-signal spec))
          (let ((process (handler-case
                             (bash-sandbox-start-argv executor spec (getf confined :argv))
                           (error (condition)
                             (if (%runner-spawn-failure-p
                                  condition (aref (getf confined :argv) 0)
                                  (shell-exec-spec-workdir spec))
                                 (error (make-sandbox-unavailable-error
                                         mode (princ-to-string condition)))
                                 (error condition))))))
            (setf (gethash process (bash-sandbox-process-facts executor))
                  (list :mode mode
                        :enforcement (getf confined :enforcement)
                        :denial-signatures (getf confined :denial-signatures)
                        :runner-failure-rules (getf confined :runner-failure-rules)
                        :runner-program (aref (getf confined :argv) 0)
                        :workdir (shell-exec-spec-workdir spec)))
            process)))))

;;; ---------------------------------------------------------------------------
;;; Settlement facts
;;; ---------------------------------------------------------------------------

(defmethod bash-sandbox-on-process-done ((executor sandbox-bash-executor)
                                         process stderr provider-rejected provider-error)
  "Stamp per-process sandbox facts before SHELL-PROCESS-DONE answers.

Full-access processes have no entry; signal deaths are not denials.  A provider
rejection exposes no public failure stage, so it is attributed to the confinement
runner only when the error independently names argv[0]; otherwise a settled runner
failure outranks denial-like diagnostics."
  (let ((facts (gethash process (bash-sandbox-process-facts executor))))
    (when facts
      (remhash process (bash-sandbox-process-facts executor))
      (let ((runner-failed
              (if provider-rejected
                  (%runner-spawn-failure-p provider-error
                                           (getf facts :runner-program)
                                           (getf facts :workdir))
                  (and (classify-runner-failure
                        (shell-process-exit-code process) stderr
                        (getf facts :runner-failure-rules))
                       t))))
        (setf (shell-process-sandbox process)
              (append (list :mode (getf facts :mode)
                            :denied (and (not runner-failed)
                                         (matches-signature
                                          (shell-process-exit-code process) stderr
                                          (getf facts :denial-signatures)))
                            :enforcement (getf facts :enforcement))
                      (when runner-failed (list :runner-failed t)))))))
  (call-next-method))
