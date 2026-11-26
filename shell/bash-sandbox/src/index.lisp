;;;; index.lisp --- the sandbox-consuming bash executor
;;;;
;;;; Port of `packages/shell/bash-sandbox/src/index.ts'.
;;;;
;;;; Registers as `ctx.shell' in place of the local executor and requires a
;;;; `ctx.sandbox' provider plus `ctx.sandboxPolicy'.  Tool calls pass the calling
;;;; session's resolved policy; direct calls fall back to the deployment policy.
;;;; `result.sandbox' reports the mode and enforcement actually used.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   Configuration is the local executor's schema, re-declared
;;;;     `static override Config' is inherited verbatim upstream.  A Common Lisp
;;;;     DEFSERVICE does not inherit its superclass's plugin CONFIG, so this service
;;;;     declares the same validator; the schema itself is still the local
;;;;     executor's, not a private copy.
;;;;   Preparation is synchronous, so `runArgv''s prepare callback is gone
;;;;     The original hands `runArgv' a callback that runs confinement under the
;;;;     same deadline.  A Common Lisp call cannot be interleaved, so this executor
;;;;     confines first and hands the resulting argv to BASH-LOCAL-RUN-ARGV; the
;;;;     deadline then covers native execution alone.  See BASH-LOCAL's header.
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
;;;;   The default mode is read from the policy service at construction
;;;;     `ctx.sandboxPolicy.defaultMode' is a property read there and the
;;;;     SANDBOX-POLICY-DEFAULT-MODE reader here; the declared injection guarantees
;;;;     the service is available when the executor is constructed.

(in-package #:eikonal.harness.shell.bash-sandbox)

;;; ---------------------------------------------------------------------------
;;; The executor
;;; ---------------------------------------------------------------------------

(cordis:defservice sandbox-bash-executor (local-bash-executor)
    ((mode :initarg :mode :initform nil :accessor bash-sandbox-executor-mode)
     (process-facts :initform (make-hash-table :test #'eq)
                    :accessor bash-sandbox-process-facts))
  :inject (list +subprocess-service-name+
                +sandbox-service-name+
                +sandbox-policy-service-name+)
  :config #'validate-config
  :documentation
  "Sandbox-consuming bash executor, registered as the `shell' service.

It wraps the exact local bash argv through `ctx.sandbox' and reports the selected
mode, enforcement, and denial facts.  MODE is the configured default mode — the
capability fact the tool layer reads — while each execution carries its own resolved
per-call policy.  PROCESS-FACTS retains each confined background process's wrap
facts until it settles, because providers may vary enforcement and diagnostic
dialect between overlapping calls.")

(defun sandbox-provider-of (executor)
  "The `sandbox' provider EXECUTOR confines through."
  (cordis:context-get (cordis:service-ctx executor) +sandbox-service-name+))

(defun sandbox-policy-of (executor)
  "The `sandbox-policy' service EXECUTOR resolves its default through."
  (cordis:context-get (cordis:service-ctx executor) +sandbox-policy-service-name+))

(defmethod initialize-instance :after ((executor sandbox-bash-executor)
                                       &key &allow-other-keys)
  "Record the capability default mode read from the policy service."
  (setf (bash-sandbox-executor-mode executor)
        (sandbox-policy-default-mode (sandbox-policy-of executor)))
  nil)

(defmethod eikonal.harness.shell.shell:shell-sandbox-mode ((executor sandbox-bash-executor))
  "The configured default mode — the capability fact the tool layer reads."
  (bash-sandbox-executor-mode executor))

;;; ---------------------------------------------------------------------------
;;; Resolving a request
;;; ---------------------------------------------------------------------------

(defmethod shell-resolve ((executor sandbox-bash-executor) request)
  "Stamp a complete per-call policy onto the local executor's resolved spec.

A tool call supplies the calling session's resolved mode and root; a lower-level
caller falls back to the deployment policy."
  (let ((spec (call-next-method)))
    (setf (getf spec :sandbox-policy)
          (or (shell-exec-request-sandbox-policy request)
              (sandbox-policy-resolve (sandbox-policy-of executor))))
    spec))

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

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, or answer NIL."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason)))))

(defmethod shell-run ((executor sandbox-bash-executor) spec)
  "Run SPEC under its resolved sandbox policy.

`danger-full-access' bypasses the provider entirely — the grant, not a probe, is
the authority there.  Every other mode confines `bash -c COMMAND' first; a runner
failure outranks denial because the command did not run."
  (let* ((policy (shell-exec-spec-sandbox-policy spec))
         (mode (getf policy :mode)))
    (if (eq mode :danger-full-access)
        (append (call-next-method) (list :sandbox (list :mode mode :denied nil)))
        (let* ((confined (sandbox-confine
                          (sandbox-provider-of executor)
                          (vector "bash" "-c" (shell-exec-spec-command spec))
                          (confined-policy policy mode)
                          (shell-exec-spec-signal spec)))
               (result (handler-case
                           (bash-local-run-argv executor spec (getf confined :argv))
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
        (call-next-method)
        (let ((confined (sandbox-confine
                         (sandbox-provider-of executor)
                         (vector "bash" "-c" (shell-exec-spec-command spec))
                         (confined-policy policy mode)
                         (shell-exec-spec-signal spec))))
          (%throw-if-aborted (shell-exec-spec-signal spec))
          (let ((process (handler-case
                             (bash-local-start-argv executor spec (getf confined :argv))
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

(defmethod bash-local-on-process-done ((executor sandbox-bash-executor)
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
