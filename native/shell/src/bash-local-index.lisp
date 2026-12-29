;;;; index.lisp --- the unconfined local bash executor
;;;;
;;;; Port of `packages/shell/bash-local/src/index.ts'.
;;;;
;;;; Local service provider for the bash capability seam over the subprocess
;;;; seam.  Public commands run as `bash -c' through the injected subprocess
;;;; provider; a subclass may reuse the same mechanics with an explicit argv.
;;;; This executor owns command defaulting, deadlines and cause classification,
;;;; the model-friendly terminal environment, and the model-facing
;;;; stdout/stderr merge for background reads.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The class is a plain native service, not a framework service
;;;;     upstream's `defservice local-bash-executor (shell-executor)' becomes an
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE:DEFINE-SERVICE class.  The source
;;;;     inherited the shell seam's service class, which is a framework service;
;;;;     a native service may not inherit it, so this class implements the native
;;;;     shell seam's SHELL-RESOLVE, SHELL-RUN, and SHELL-START generics directly.
;;;;     The composition provides the instance under
;;;;     EIKONAL.HARNESS.NATIVE.SHELL:+SHELL-SERVICE-NAME+ through the compat
;;;;     row's `:provide' alist, the counterpart of the inherited base class
;;;;     pinning its service name.
;;;;   The dependencies are constructor arguments
;;;;     `ctx.subprocess' was resolved from the service's context and the
;;;;     `settings' section from an injected context.  SUBPROCESS, SETTINGS, and
;;;;     the registration CONTEXT arrive as constructor arguments instead, and
;;;;     the row's configuration as CONFIGURATION.  No body resolves a service
;;;;     through a context lookup.
;;;;   Configuration is resolved once, and the live section is layered over it
;;;;     `static override Config' is inherited verbatim upstream, and
;;;;     `ctx.inject([\"settings\"])' installs a section that outranks it.  The
;;;;     validated composition entry is the base layer; when a SETTINGS provider
;;;;     is injected, ACTIVATE registers the `bash' section over it and DEACTIVATE
;;;;     withdraws it.  The namespace belongs to the executor's own lifecycle, so
;;;;     RELOAD-SERVICE keeps it, and a disposed settings provider falls back to
;;;;     the composition entry instead of failing a command.
;;;;   Preparation is synchronous, so the race against cancellation is gone
;;;;     `runArgv' accepts either an argv or a prepare function and races the
;;;;     function against `cancelled'; a Common Lisp call cannot be interleaved,
;;;;     so the function form collapses to one call and the pre-abort check that
;;;;     guards it.  SHELL-RUN's `bash -c' argv is the base case; a subclass that
;;;;     replaces it prepares first and calls BASH-LOCAL-RUN-ARGV with the argv.
;;;;   The environment is an alist, layered by MERGE-ENV
;;;;     `{...ENV_OVERRIDES, ...spec.env, ...spec.dshEnv}' is an alist built
;;;;     later-wins, because a Common Lisp alist keeps duplicate names where a
;;;;     JavaScript spread does not.
;;;;   A promise is its value, and a rejection is a condition
;;;;     `ctx.subprocess.spawn(...)' is a call, `handle.done' is a blocking read,
;;;;     and the JS `Promise' continuations live on the process class; see
;;;;     PROCESS.LISP's header.
;;;;   `process.cwd()' is the working directory without its trailing separator
;;;;     UIOP hands back a directory pathname whose namestring ends in a
;;;;     separator, where `process.cwd()' returns none; the driver and the host
;;;;     loader trim it the same way.

(in-package #:eikonal.harness.native.bash-local)

;;; ---------------------------------------------------------------------------
;;; The executor
;;; ---------------------------------------------------------------------------

(define-service local-bash-executor
    (:documentation
     "Local bash executor over the subprocess provider, provided to the tree as `shell'.

Bounded output, spill files, managed-range SIGTERM→SIGKILL escalation, and
quiescence are the subprocess provider's mechanics; this executor supplies their
configured budgets per spawn, so a still-running background process stays managed
(killed and joined at composition teardown) even across an executor reload.

SUBPROCESS is the provider to spawn through.  CONFIGURATION is the row's own
settings plist, validated once and used as the base layer.  SETTINGS is the
optional native settings provider whose `bash' section outranks that base, and
CONTEXT is the Cordis context that owns the section's registration.  All four are
constructor arguments; nothing here reads a service from a context.

ACTIVATE registers the optional settings section, and DEACTIVATE withdraws it in
reverse, so the namespace's lifetime is the executor's own.")
  ((subprocess :initarg :subprocess :reader bash-local-executor-subprocess)
   (configuration :initarg :configuration :initform nil
                  :reader bash-local-executor-configuration)
   (settings :initarg :settings :initform nil
             :reader bash-local-executor-settings)
   (context :initarg :context :initform nil
            :reader bash-local-executor-context)
   (resolved-configuration :initform nil
                           :accessor bash-local-executor-resolved-configuration)
   (source :initform nil :accessor bash-local-executor-source)
   (settings-section :initform nil :accessor bash-local-executor-settings-section)))

(defun bash-local-executor-config (executor)
  "The currently authoritative resolved config of EXECUTOR.

The settings section when one is installed and its provider is live, the
composition entry otherwise.  Every field is read through this function at each
command, so nothing derived from the source needs rebuilding when the document
changes."
  (funcall (bash-local-executor-source executor)))

(defun %composition-source (executor)
  "A thunk answering the validated composition entry of EXECUTOR."
  (let ((entry (bash-local-executor-resolved-configuration executor)))
    (lambda () entry)))

(defmethod initialize-instance :after ((executor local-bash-executor)
                                       &key &allow-other-keys)
  "Validate the composition entry before the first command.

A refused entry fails the construction rather than the first execution, and the
validated plist becomes the executor's base layer and default source."
  (setf (bash-local-executor-resolved-configuration executor)
        (resolve-configuration
         (or (bash-local-executor-configuration executor)
             (make-bash-local-config '())))
        (bash-local-executor-source executor)
        (%composition-source executor))
  nil)

;;; ---------------------------------------------------------------------------
;;; The optional settings section
;;; ---------------------------------------------------------------------------

(defun %install-settings-section (executor)
  "Register the `bash' section over the composition entry, when one is injected.

The registration belongs to the executor's registration CONTEXT, and the section's
base layer is the validated entry, so a settings document can override every
limit without changing the executor's own defaults.  The source thunk reads the
scope at each command, which is what makes a committed section reach the very next
command without a reload."
  (let ((settings (bash-local-executor-settings executor))
        (context (bash-local-executor-context executor)))
    (when (and settings context)
      (let* ((entry (bash-local-executor-resolved-configuration executor))
             (scope (settings-register
                     settings context +shell-settings-namespace+ bash-local-config-native-schema
                     (list :base entry
                           :validate #'assert-serviceable-bash-config)))
             (source (lambda ()
                       ;; Losing the provider is not an executor failure: the
                       ;; section it held has stopped resolving, so fall back to
                       ;; the composition entry the way an unloaded injection
                       ;; fiber did upstream.
                       (if (settings-stopped-p settings)
                           entry
                           (settings-scope-get scope)))))
        (setf (bash-local-executor-settings-section executor) scope
              (bash-local-executor-source executor) source)
        scope))))

(defun %release-settings-section (executor)
  "Withdraw the `bash' section EXECUTOR registered, if it registered one.

The section's lifetime is the executor's, not the settings provider's: a reload
or teardown of the executor must leave no namespace behind, and a later ACTIVATE
re-registers it.  The registration's context effect is left to the context's own
unload as a no-op second removal."
  (let ((settings (bash-local-executor-settings executor))
        (section (bash-local-executor-settings-section executor)))
    (when (and settings section)
      (remhash +shell-settings-namespace+ (settings-registrations settings))
      (setf (settings-registration-order settings)
            (remove +shell-settings-namespace+
                    (settings-registration-order settings)
                    :test #'equal)))
    (setf (bash-local-executor-settings-section executor) nil)
    (setf (bash-local-executor-source executor) (%composition-source executor))
    nil))

(defmethod activate ((executor local-bash-executor))
  "Register the optional settings section, answering EXECUTOR."
  (%release-settings-section executor)
  (%install-settings-section executor)
  executor)

(defmethod deactivate ((executor local-bash-executor))
  "Withdraw the settings section this executor owns.

The subprocess provider owns every spawned range; this service only releases its
own settings registration, and is safe after a partial ACTIVATE."
  (%release-settings-section executor)
  (values))

;;; ---------------------------------------------------------------------------
;;; The capability fact
;;; ---------------------------------------------------------------------------

(defmethod shell-sandbox-mode ((executor local-bash-executor))
  "This executor never confines, so it advertises no sandbox mode.

The source inherited this answer from the shell seam's base class; a native
provider that implements the protocol directly states it here."
  (declare (ignore executor))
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
                                    (getf config :timeout-ms)
                                    (getf config :max-timeout-ms)
                                    "bash-local: request.timeoutMs"))
         (stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request)
                               (getf config :max-output-bytes))))
    (assert-positive-finite "request.stdoutMaxBytes" stdout-max-bytes)
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request)
                               (getf config :cwd)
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

(defun bash-local-run-argv (executor spec argv)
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
                         (bash-local-executor-subprocess executor)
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

(defun bash-local-start-argv (executor spec argv)
  "Start ARGV under SPEC's background lifecycle, and answer the live handle.

Background runs ignore the timeout: a caller stops them through the handle's kill or
SPEC's signal.  A provider refusal propagates unchanged; a published handle stays
managed by the subprocess service, so it survives an executor-only reload and dies
with the service."
  ;; Background runs ignore timeoutMs; callers stop them through kill() or spec.signal.
  (%throw-if-aborted (shell-exec-spec-signal spec))
  (let* ((config (bash-local-executor-config executor))
         (handle (subprocess-spawn
                  (bash-local-executor-subprocess executor)
                  (bash-local-spawn-spec executor spec argv
                                         (getf config :max-output-bytes)
                                         (shell-exec-spec-signal spec)))))
    (make-bash-shell-process executor spec handle)))
