;;;; index.lisp --- the local bash executor
;;;;
;;;; Port of `packages/shell/bash-local/src/index.ts'.
;;;;
;;;; Local service provider for the bash capability seam over the subprocess seam.
;;;; Public commands run as `bash -c' through `ctx.subprocess'; a subclass may reuse
;;;; the same mechanics with an explicit argv.  This executor owns command
;;;; defaulting, deadlines and cause classification, the model-friendly terminal
;;;; environment, and the model-facing stdout/stderr merge for background reads.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The service is a DEFSERVICE, and its CONFIG is the schema
;;;;     `static Config' on a subclass becomes the service's CONFIG, so the schema
;;;;     validates the composition entry before the instance is constructed, as it
;;;;     does for every other ported service.  The service registers under the
;;;;     `shell' name inherited from SHELL-EXECUTOR's base class.
;;;;   `ctx.inject(['settings'])' is CONTEXT-INJECT
;;;;     The optional settings section is installed from an injected context, and
;;;;     the callbacks receive the already-validated section, exactly as upstream.
;;;;   Preparation is synchronous, so the race against cancellation is gone
;;;;     `runArgv' accepts either an argv or a prepare function and races the
;;;;     function against `cancelled'; a Common Lisp call cannot be interleaved, so
;;;;     the function form collapses to one call and the pre-abort check that
;;;;     guards it.  A subclass that replaces the public command's argv therefore
;;;;     prepares first and calls this with the argv.  The `spawnRequested' answer
;;;;     survives only as the fact that this always returns after spawning; the
;;;;     preparation-timeout result has no counterpart.
;;;;   The environment is an alist, layered by MERGE-ENV
;;;;     `{...ENV_OVERRIDES, ...spec.env, ...spec.dshEnv}' is an alist built
;;;;     later-wins, because a Common Lisp alist keeps duplicate names where a
;;;;     JavaScript spread does not.
;;;;   A promise is its value, and a rejection is a condition
;;;;     `ctx.subprocess.spawn(...)' is a call, `handle.done' is a blocking read,
;;;;     and the JS `Promise' continuations live on the process class; see
;;;;     PROCESS.LISP's header.
;;;;   `process.cwd()' is the working directory without its trailing separator
;;;;     UIOP hands back a directory pathname whose namestring ends in a separator,
;;;;     where `process.cwd()' returns none; BOOT.APP-BOOT and CORDIS-LOADER trim it
;;;;     the same way.
;;;;   The subprocess service is read from the executor's own context
;;;;     `ctx.subprocess' is the property this port resolves by
;;;;     +SUBPROCESS-SERVICE-NAME+ from the service's context, which the declared
;;;;     injection fills.

(in-package #:eikonal.harness.shell.bash-local)

;;; ---------------------------------------------------------------------------
;;; The executor
;;; ---------------------------------------------------------------------------

(cordis:defservice local-bash-executor (shell-executor)
    ((source :initform nil :accessor bash-local-executor-source))
  :inject (list +subprocess-service-name+)
  :config #'validate-config
  :documentation
  "Local bash executor over `ctx.subprocess'.

Bounded output, spill files, managed-range SIGTERM→SIGKILL escalation, and
quiescence are the subprocess service's mechanics; this executor supplies their
configured budgets per spawn, so a still-running background process stays managed
(killed and joined at composition teardown) even across an executor reload.

SOURCE answers the currently authoritative config: the settings section when one is
mounted, the composition entry otherwise.")

(defun bash-local-executor-config (executor)
  "The currently authoritative resolved config of EXECUTOR."
  (make-bash-local-config (funcall (bash-local-executor-source executor))))

(defmethod initialize-instance :after ((executor local-bash-executor)
                                       &key &allow-other-keys)
  "Validate the composition entry, then join the `shell' settings section."
  (let* ((entry (cordis:service-config executor))
         (ctx (cordis:service-ctx executor)))
    (assert-serviceable-bash-config entry)
    (setf (bash-local-executor-source executor) (lambda () entry))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx settings-config)
       (declare (ignore settings-config))
       (settings-install-section
        (cordis:context-get settings-ctx 'settings)
        settings-ctx +shell-settings-namespace+ +config-schema+ entry
        (list :validate #'assert-serviceable-bash-config
              ;; Every field is read through the getter at each command, so nothing
              ;; derived from the source needs rebuilding when the document changes.
              :set-source (lambda (source)
                            (setf (bash-local-executor-source executor) source))
              :on-change (lambda () nil))
        :owner ctx))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Resolving a request
;;; ---------------------------------------------------------------------------

(defmethod shell-resolve ((executor local-bash-executor) request)
  "Fill WORKDIR and TIMEOUT-MS from the config, and cap the timeout.

WORKDIR is the request's, else the config's `cwd', else the working directory;
TIMEOUT-MS is the request's, else the config's `timeoutMs', capped at
`maxTimeoutMs'; STDOUT-MAX-BYTES is the request's, else `maxOutputBytes'.  The
optional signal, stdin, env, and dsh-env members are carried through verbatim, and
the sandbox policy is always stamped — inert here, because this executor never
confines."
  (let* ((config (bash-local-executor-config executor))
         (timeout-ms (clamp-timeout (shell-exec-request-timeout-ms request)
                                    (bash-local-config-timeout-ms config)
                                    (bash-local-config-max-timeout-ms config)
                                    "bash-local: request.timeoutMs"))
         (stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request)
                               (bash-local-config-max-output-bytes config))))
    (assert-positive-finite "request.stdoutMaxBytes" stdout-max-bytes)
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request)
                               (bash-local-config-cwd config)
                               (bash-local-current-directory))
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
            (list :sandbox-policy (shell-exec-request-sandbox-policy request)))))

;;; ---------------------------------------------------------------------------
;;; Spawning
;;; ---------------------------------------------------------------------------

(defun bash-local-current-directory ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun bash-local-subprocess (executor)
  "The subprocess provider EXECUTOR spawns through."
  (cordis:context-get (cordis:service-ctx executor) +subprocess-service-name+))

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

(defun bash-local-spawn-spec (executor spec argv stdout-max-bytes signal)
  "Map SPEC and explicit ARGV onto a fully-specified subprocess spawn.

The three env layers merge so the trusted `dshEnv' snapshot beats both the caller's
env and the terminal overrides; the subprocess service applies its ambient scrub
first, then merges this whole map."
  (let ((config (bash-local-executor-config executor)))
    (list :argv argv
          :cwd (shell-exec-spec-workdir spec)
          :stdio (list :stdin (if (member :stdin spec)
                                  (list :data (shell-exec-spec-stdin spec))
                                  :ignore)
                       :stdout (list :max-bytes stdout-max-bytes
                                     :spill (list :max-bytes
                                                  (bash-local-config-max-spill-bytes config)))
                       :stderr (list :max-bytes (bash-local-config-max-output-bytes config)
                                     :spill (list :max-bytes
                                                  (bash-local-config-max-spill-bytes config))))
          :grace-ms (bash-local-config-grace-ms config)
          :signal signal
          :env (merge-env +env-overrides+
                          (shell-exec-spec-env spec)
                          (shell-exec-spec-dsh-env spec)))))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, or answer NIL.

The original's `signal.throwIfAborted()'.  A signal that carried no reason still
has to become a condition, so its rendering is signalled in that case."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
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

(defun bash-local-collected (handle)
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
;;; Foreground execution
;;; ---------------------------------------------------------------------------

(defmethod shell-run ((executor local-bash-executor) spec)
  "Run SPEC's command as `bash -c', with the foreground lifecycle."
  (bash-local-run-argv executor spec
                       (vector "bash" "-c" (shell-exec-spec-command spec))))

(defmethod bash-local-run-argv ((executor local-bash-executor) spec argv)
  "Run ARGV under SPEC's foreground lifecycle, and answer the result.

Order matters here, as upstream: a preparation context is closed, then the process
runs on the fused deadline signal.  No timeout applies after the fact; the result
reports the effective timeout, and classifies the FIRST cause to cut the command
short — the executor's own timeout, the caller's cancellation, or neither.
SHELL-RUN's `bash -c' argv is the base case; a subclass passes its own."
  (%throw-if-aborted (shell-exec-spec-signal spec))
  (let ((deadline (make-deadline (shell-exec-spec-signal spec)
                                 (/ (shell-exec-spec-timeout-ms spec) 1000)
                                 "BASH_TIMEOUT")))
    (unwind-protect
         (let* ((fused (deadline-signal deadline))
                (handle (subprocess-spawn
                         (bash-local-subprocess executor)
                         (bash-local-spawn-spec executor spec argv
                                                (shell-exec-spec-stdout-max-bytes spec)
                                                fused)))
                (outcome (subprocess-handle-done handle))
                (collected (bash-local-collected handle))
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

(defmethod shell-start ((executor local-bash-executor) spec)
  "Prepare and publish a live background handle for SPEC's command."
  (bash-local-start-argv executor spec
                         (vector "bash" "-c" (shell-exec-spec-command spec))))

(defmethod bash-local-start-argv ((executor local-bash-executor) spec argv)
  "Start ARGV under SPEC's background lifecycle, and answer the live handle.

Background runs ignore the timeout: a caller stops them through the handle's kill or
SPEC's signal.  A provider refusal propagates unchanged; a published handle stays
managed by the subprocess service, so it survives an executor-only reload and dies
with the service."
  ;; Background runs ignore timeoutMs; callers stop them through kill() or spec.signal.
  (%throw-if-aborted (shell-exec-spec-signal spec))
  (let* ((config (bash-local-executor-config executor))
         (handle (subprocess-spawn
                  (bash-local-subprocess executor)
                  (bash-local-spawn-spec executor spec argv
                                         (bash-local-config-max-output-bytes config)
                                         (shell-exec-spec-signal spec)))))
    (make-bash-shell-process executor spec handle)))
