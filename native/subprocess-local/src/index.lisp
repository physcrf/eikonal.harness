;;;; index.lisp --- the local subprocess backend
;;;;
;;;; Port of `subprocess/subprocess-local/src/index.ts'.
;;;;
;;;; LOCAL-SUBPROCESS-RUNTIME is the provider of the `subprocess' capability that
;;;; resolves executables in the host's POSIX execution world and starts managed
;;;; child processes with the spec's per-stream stdio dispositions.  Every spawn
;;;; owns a process group, normal disposal terminates and joins every live group,
;;;; and the host's own exit force-stops whatever is still running.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   There is no containment selection, and no warning to issue
;;;;     `selectContainmentMode' probes for a Linux user scope or a Windows job and
;;;;     falls back to the detached process group, warning once that containment is
;;;;     weaker.  Only the fallback is ported, so there is no selection and no
;;;;     surprise to warn about: weaker containment is what this backend is.  See
;;;;     SPAWN.LISP's header for the unported family and what its absence costs.
;;;;
;;;;   There is no configuration, because the original has none
;;;;     Every disposition and limit arrives on the spec, so the service holds one
;;;;     test seam, `internals', and nothing else.  The port spells that seam
;;;;     LOCAL-SUBPROCESS-RUNTIME-INTERNALS and gives it one member, `:spill-dir',
;;;;     which is the only member the port's one path reads.
;;;;
;;;;   The live sets are one list, under a lock
;;;;     `live' is a Set of handles and `terminals' another, with a Set of control
;;;;     channels beside them.  The control channels have no counterpart here (see
;;;;     SPAWN.LISP) and terminals arrive with the PTY in the next batch, so
;;;;     disposal has one list to walk; it is kept under a mutex because a release
;;;;     thread and a disposal can run at the same time, which a JavaScript Set
;;;;     would not need and a Lisp list does.
;;;;
;;;;   The host-exit hook is registered and removed by the service lifecycle
;;;;     `process.prependListener("exit", onHostExit)' sits in the constructor and
;;;;     the plugin effect removes it after the async dispose.  Here ACTIVATE
;;;;     registers SB-EXT's own exit hook and DEACTIVATE disposes the live
;;;;     processes and then removes the hook, which is the same order the source's
;;;;     effect has.  See %REGISTER-EXIT-HOOK.
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice local-subprocess-runtime (subprocess-runtime)' becomes
;;;;     a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The source inherits the
;;;;     seam's abstract SUBPROCESS-RUNTIME, which is a `cordis:service': a native
;;;;     class that inherited it would be activated a second time once the compat
;;;;     adapter provides the instance under the seam's key.  This class therefore
;;;;     implements SUBPROCESS-RESOLVE-EXECUTABLE, SUBPROCESS-TERMINAL-ENVIRONMENT,
;;;;     SUBPROCESS-SPAWN, and SUBPROCESS-SPAWN-TERMINAL directly, and the
;;;;     composition provides it under
;;;;     EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS:+SUBPROCESS-SERVICE-NAME+ through
;;;;     the adapter's `:provide' alist.  There is no configuration to inject
;;;;     (the original has none); INTERNALS remains the one constructor argument,
;;;;     and no body resolves a service through `cordis:context-get'.
;;;;
;;;;   Disposal is synchronous and does not destroy control channels
;;;;     `disposeManagedProcesses' awaits each handle's direct result and range
;;;;     exit, then closes every caller-owned control channel and awaits its
;;;;     `close'.  There is no control channel to close here, and nothing to await
;;;;     beyond the two waits each handle already offers.
;;;;
;;;;   A provider failure during disposal is collected and rethrown
;;;;     The original rethrows the single failure as itself and several as an
;;;;     AggregateError.  Here one failure is signalled unchanged and several
;;;;     arrive as SUBPROCESS-TEARDOWN-ERROR, so both readings survive.

(in-package #:eikonal.harness.native.subprocess-local)

(defconstant +executable-path-separator+ #\:
  "The character PATH entries are separated by on POSIX.

`path.delimiter' is `:` on POSIX and `;` on Windows; only the POSIX branch is
ported, as everywhere else in this backend.")

;;; ---------------------------------------------------------------------------
;;; Executable resolution
;;; ---------------------------------------------------------------------------

(defun %absolute-command-p (command)
  "Whether COMMAND is spelled as an absolute path."
  (and (plusp (length command)) (char= (char command 0) #\/)))

(defun %normalize-absolute (path)
  "PATH with empty, `.`, and `..` segments folded away.

The original gets this from `path.resolve'; the same folding appears in
EIKONAL.HARNESS.SPILL.SPILL-LOCAL, which needs it for the same reason and does not export it."
  (let ((segments '()))
    (dolist (segment (uiop:split-string path :separator "/"))
      (cond ((or (string= segment "") (string= segment ".")) nil)
            ((string= segment "..") (pop segments))
            (t (push segment segments))))
    (if segments
        (format nil "/~{~a~^/~}" (nreverse segments))
        "/")))

(defun %absolute-path (path)
  "PATH made absolute and normalized against the working directory."
  (%normalize-absolute
   (namestring (merge-pathnames (uiop:parse-native-namestring path)
                                (uiop:getcwd)))))

(defun %resolve-candidate (directory command)
  "COMMAND resolved against one PATH DIRECTORY, made absolute and normalized.

`path.resolve(process.cwd(), directory, command)' folds an empty or `.` directory
back onto the working directory, and an absolute directory is used as it stands.
Upstream resolves the extension-less POSIX case, so the command is the whole name."
  (%absolute-path
   (cond ((string= directory "") command)
         ((char= (char directory (1- (length directory))) #\/)
          (concatenate 'string directory command))
         (t (concatenate 'string directory "/" command)))))

(defun %executable-candidates (command env)
  "Every path a bare COMMAND is looked for on, in PATH order.

An empty or missing PATH contributes nothing but the working directory, which is
what an empty entry means in a PATH.

UIOP:SPLIT-STRING takes a sequence of separator characters rather than one, so the
single separator is wrapped in a list here."
  (let ((path (%environment-value env "PATH")))
    (loop for directory in (uiop:split-string (or path "")
                                              :separator (list +executable-path-separator+))
          collect (%resolve-candidate directory command))))

(defun %executable-file-p (path)
  "Whether PATH is a regular file this process may execute.

Both halves matter: a directory is not a program, and a file without the execute
bit is not one either."
  (and (handler-case (sb-posix:s-isreg (sb-posix:stat-mode (sb-posix:stat path)))
         (sb-posix:syscall-error () nil))
       (handler-case (progn (sb-posix:access path sb-posix:x-ok) t)
         (sb-posix:syscall-error () nil))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service local-subprocess-runtime
    (:documentation
     "The local subprocess backend, the native implementation of the `subprocess'
seam.

Executables are resolved in the host's POSIX execution world and child processes
run in process groups this backend owns.  No configuration is read: every
disposition and limit arrives on the spec, so deployment-varying choices stay with
the caller's config, and INTERNALS carries the one test seam (`:SPILL-DIR').

The class implements the seam's four protocol generics directly.  It does NOT
inherit SUBPROCESS-RUNTIME, because that class is a `cordis:service'; the
composition provides this instance under
EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS:+SUBPROCESS-SERVICE-NAME+ through the compat
adapter's `:provide' alist instead.

ACTIVATE registers the host-exit hook.  DEACTIVATE terminates every live managed
process, waits for its range to empty, and then removes the hook — the order the
source's context effect has; see %REGISTER-EXIT-HOOK.")
  ((internals :initarg :internals :initform nil
              :accessor local-subprocess-runtime-internals)
   (live :initform nil :accessor %runtime-live)
   (lock :initform (eikonal.harness.threads:make-mutex :name "local subprocess live set")
         :reader %runtime-lock)
   (exit-hook-unregister :initform nil :accessor %runtime-exit-hook-unregister)))

(defmethod activate ((runtime local-subprocess-runtime))
  "Register the host-exit hook that force-stops whatever is still running.

The hook is the counterpart of the source's `process.prependListener(\"exit\",
onHostExit)' and is registered for the service's whole active lifetime."
  (setf (%runtime-exit-hook-unregister runtime)
        (%register-exit-hook
         (lambda () (%terminate-all-for-host-exit runtime))))
  runtime)

(defmethod deactivate ((runtime local-subprocess-runtime))
  "Terminate and join every live managed process, then remove the host-exit hook.

This is the source effect's disposer body.  It is safe after a partial ACTIVATE:
the live set starts empty and the unregisterer starts NIL, so both steps are
no-ops when activation never ran."
  (%dispose-managed-processes runtime)
  (let ((unregister (%runtime-exit-hook-unregister runtime)))
    (when unregister (funcall unregister))
    (setf (%runtime-exit-hook-unregister runtime) nil))
  (values))

(defun %add-live (runtime handle)
  (eikonal.harness.threads:with-mutex ((%runtime-lock runtime))
    (push handle (%runtime-live runtime)))
  handle)

(defun %forget-live (runtime handle)
  (eikonal.harness.threads:with-mutex ((%runtime-lock runtime))
    (setf (%runtime-live runtime) (remove handle (%runtime-live runtime))))
  nil)

(defun %live-handles (runtime)
  (eikonal.harness.threads:with-mutex ((%runtime-lock runtime))
    (copy-list (%runtime-live runtime))))

(defun %terminate-all-for-host-exit (runtime)
  "Force-stop every live managed range, for a host that is exiting.

One target that cannot be signalled must not stop the next, which is the original's
own reason for catching per handle."
  (dolist (handle (%live-handles runtime))
    (handler-case (%force-stop-handle handle)
      (error () nil)))
  nil)

(defgeneric %start-termination (handle)
  (:documentation
   "Ask HANDLE to begin terminating its managed range, without waiting for it.

The service's disposal walks one list that holds both kinds of handle this provider
starts — a managed child process and a terminal session — and what disposal means
differs between them, so the two members disposal needs are generic functions and each
handle class answers for its own range.  The request comes first for every handle, so
a slow range does not delay the signal that would end the next one.")
  (:method ((handle local-subprocess-handle))
    (subprocess-handle-terminate handle)))

(defgeneric %join-handle (handle)
  (:documentation
   "Wait for HANDLE's managed range to be empty, and answer.

This is the half that has to differ: a child process range empties when its group is
gone, and a terminal session empties when every member of the shell's session is.")
  (:method ((handle local-subprocess-handle))
    (subprocess-handle-done handle)
    (subprocess-handle-wait-for-exit handle)))

(defgeneric %force-stop-handle (handle)
  (:documentation
   "Force-stop HANDLE's managed range without waiting, for a host that is exiting.")
  (:method ((handle local-subprocess-handle))
    (%terminate-for-host-exit handle)))

(defun %dispose-managed-processes (runtime)
  "Terminate and join every live managed process, then report what failed.

Termination is requested for all of them before any is awaited, so a slow range does
not delay the signal that would end the next one.  Both the command's own outcome and
its managed range are awaited, which is what keeps a survivor from outliving the fiber.
A handle that cannot be joined is left in the live set, so the host-exit hook can still
force-stop it."
  (let ((handles (%live-handles runtime))
        (failures '()))
    (dolist (handle handles)
      (%start-termination handle))
    (dolist (handle handles)
      (handler-case
          (progn (%join-handle handle)
                 (%forget-live runtime handle))
        (error (condition) (push condition failures))))
    (when failures
      (%terminate-all-for-host-exit runtime)
      (if (rest failures)
          (error 'subprocess-teardown-error :failures (nreverse failures))
          (error (first failures)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The seam members
;;; ---------------------------------------------------------------------------

(defmethod subprocess-resolve-executable ((runtime local-subprocess-runtime)
                                          command &optional env signal)
  "Resolve COMMAND to a canonical executable path in this execution world.

An absolute COMMAND is verified as it stands; a bare name is searched through the
scrubbed PATH that ENV's explicit entries are merged into; a relative COMMAND
containing a separator is refused.  The environment is materialized once, so the
search sees exactly what a child started with the same spec would."
  (when (zerop (length command))
    (error 'empty-executable-command-error))
  (%throw-if-aborted signal)
  (let ((environment (child-env env))
        (absolute (%absolute-command-p command)))
    (when (and (not absolute) (find #\/ command))
      (error 'relative-executable-command-error :command command))
    (dolist (candidate (if absolute
                           (list command)
                           (%executable-candidates command environment)))
      (%throw-if-aborted signal)
      (when (%executable-file-p candidate)
        (return-from subprocess-resolve-executable candidate)))
    (%throw-if-aborted signal)
    (error 'eikonal.harness.subprocess.subprocess:subprocess-executable-not-found-error
           :command command
           :absolute absolute)))

(defmethod subprocess-terminal-environment ((runtime local-subprocess-runtime)
                                             &optional signal)
  "Inspect the shell-selection facts of this execution environment.

The platform is always POSIX here, and the default shell is the exported `SHELL'
when there is one and the passwd entry otherwise — the same preference
`userInfo().shell' backs up there."
  (declare (ignore runtime))
  (%throw-if-aborted signal)
  (let* ((shell (sb-posix:getenv "SHELL"))
         (shell (if (and shell (plusp (length shell)))
                    shell
                    (let ((entry (sb-posix:getpwuid (sb-posix:getuid))))
                      (when entry (sb-posix:passwd-shell entry))))))
    (if shell
        (list :platform :posix :default-shell shell)
        (list :platform :posix))))

(defmethod subprocess-spawn ((runtime local-subprocess-runtime) spec)
  "Start one managed child process from the fully specified SPEC.

The spec's synchronous refusals are checked first, then its program is resolved,
then the process is started; the handle is retained until its managed range is
empty, and the thread that releases it runs alongside, so `done' and
`wait-for-exit' can be called at any time, by anyone."
  (validate-subprocess-spec spec)
  (let* ((argv (spawn-spec-argv spec))
         (program (subprocess-resolve-executable runtime (aref argv 0)
                                                 (spawn-spec-env spec)))
         (handle (spawn-subprocess spec program
                                   (local-subprocess-runtime-internals runtime))))
    (%add-live runtime handle)
    (eikonal.harness.threads:make-thread
     (lambda ()
       ;; Ownership ends when the whole managed range is gone, not at the
       ;; command's own settlement: a TERM-trapping helper that outlives the leader
       ;; has to stay owned so teardown can still escalate it.
       (handler-case
           (progn (subprocess-handle-done handle)
                  (subprocess-handle-wait-for-exit handle)
                  (%forget-live runtime handle))
         (error () nil)))
     :name "subprocess release")
    handle))
