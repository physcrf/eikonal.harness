;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Every case drives a REAL `bash' through the REAL local subprocess provider,
;;;; the way a deployment mounts them, and tears its context down afterwards so a
;;;; case never leaves a process behind.  The spill directory is one scratch tree
;;;; for the whole run.
;;;;
;;;; Difference from the source suite:
;;;;
;;;;   The executor is constructed with its dependencies and mounted as a native service
;;;;     The source loaded the Cordis plugin `local-bash-executor', whose base
;;;;     class resolved `ctx.subprocess' and registered itself under the inherited
;;;;     `shell' name.  Here the fixture resolves the subprocess instance with
;;;;     HOST-SERVICE, constructs MAKE-LOCAL-BASH-EXECUTOR from it and the row's
;;;;     configuration, and MOUNT-NATIVE-SHELL provides it under the shell seam's
;;;;     exact key — the same wiring a tree row performs.  A consumer's
;;;;     HOST-SERVICE read and protocol calls meet the same object production code
;;;;     would; disposing the mount's fiber withdraws the key and stops the native
;;;;     context.

(in-package #:eikonal.harness.native.bash-local/tests)

(def-suite bash-local-suite
  :description "The local bash executor: foreground runs, deadlines and cause classification, resolved specs, and background process handles.")

(in-suite bash-local-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun wait-until (predicate &key (seconds 20))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

(defun pid-alive-p (pid)
  "Whether PID names a live process, as `kill(pid, 0)' answers."
  (handler-case (progn (sb-posix:kill pid 0) t)
    (sb-posix:syscall-error () nil)))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *counter* 0 "Makes every scratch name this run mints distinct.")

(defun %suffix ()
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-bash-local-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (string-right-trim (list #\/) (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (string-right-trim (list #\/) path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (string-right-trim (list #\/) (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defvar *scratch-dirs* '() "Scratch directories this run created.")

(defun remove-scratch (path)
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defvar *spill-dir* nil "The spill directory the whole run shares.")

(defun subprocess-provider (ctx)
  "The subprocess provider CTX provides, read through the adapter's lookup."
  (host-service ctx +subprocess-service-name+))

(defun shell-of (ctx)
  "The shell executor CTX provides, read through the adapter's lookup."
  (host-service ctx +shell-service-name+))

(defun mount-bash-local (ctx &key configuration settings context)
  "Construct the native executor over CTX's services and mount it as `shell'.

CONFIGURATION is the row's settings plist, SETTINGS the optional native settings
provider, and CONTEXT the Cordis context that owns the section's registration.
Answers (VALUES EXECUTOR FIBER), the mounting fiber being the source suite's
`executor' fiber."
  (let ((executor (make-local-bash-executor
                   :subprocess (subprocess-provider ctx)
                   :configuration (make-bash-local-config (or configuration '()))
                   :settings settings
                   :context context)))
    (mount-native-shell ctx executor)))

(defun config (&rest overrides)
  "A row config plist with OVERRIDES layered over the cases' short grace."
  (let ((base (list :grace-ms 200)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf base key) value))
    base))

(defun setup (&optional overrides)
  "A context with the real local provider and the executor under test.

Answers (VALUES CTX BASH PROVIDER)."
  (let ((ctx (host:make-context)))
    (make-native-subprocess ctx :spill-dir *spill-dir*)
    (mount-bash-local ctx :configuration (apply #'config overrides))
    (values ctx (shell-of ctx) (subprocess-provider ctx))))

(defun call-with-setup (overrides body)
  "Run BODY over a fresh deployment and dispose it afterwards.

BODY receives (VALUES CTX BASH PROVIDER)."
  (multiple-value-bind (ctx bash provider) (setup overrides)
    (unwind-protect (funcall body ctx bash provider)
      (ignore-errors (host:fiber-dispose (host:context-fiber ctx))))))

(defmacro with-setup ((ctx bash &optional provider overrides) &body body)
  "Bind the deployment over OVERRIDES, and dispose it afterwards."
  `(call-with-setup (list ,@overrides)
     (lambda (,ctx ,bash ,provider) (declare (ignorable ,ctx ,bash ,provider)) ,@body)))

;;; ---------------------------------------------------------------------------
;;; Reading a background handle until it has produced something
;;; ---------------------------------------------------------------------------

(defun read-until (process expected &key (timeout-ms 5000))
  "Read PROCESS until the accumulated delta contains EXPECTED, and answer it.

Reads never re-deliver, so the caller gets everything produced up to the match."
  (let ((deadline (+ (get-internal-real-time)
                     (* (/ timeout-ms 1000) internal-time-units-per-second)))
        (all ""))
    (loop
      (setf all (concatenate 'string all (shell-process-read-delta
                                          (shell-process-read-output process))))
      (when (search expected all) (return all))
      (when (> (get-internal-real-time) deadline)
        (error "process output did not include ~s; accumulated ~s" expected all))
      (sleep 0.02))))

;;; ---------------------------------------------------------------------------
;;; A scripted subprocess provider
;;; ---------------------------------------------------------------------------

(defclass fake-reader (subprocess-output-reader)
  ((text :initarg :text :initform "" :reader fake-reader-text)))

(defmethod subprocess-output-reader-read-from ((reader fake-reader) from-byte)
  (list :text (subseq (fake-reader-text reader) from-byte)
        :next-offset (length (fake-reader-text reader))
        :lossy nil))

(defclass fake-handle (subprocess-handle)
  ((failure :initarg :failure :initform nil :accessor fake-handle-failure)
   (outcome :initarg :outcome :initform nil :accessor fake-handle-outcome)))

(defmethod subprocess-handle-done ((handle fake-handle))
  (let ((failure (fake-handle-failure handle)))
    (if failure (error failure) (fake-handle-outcome handle))))

(defmethod subprocess-handle-terminate ((handle fake-handle))
  (declare (ignore handle))
  nil)

(defclass scripted-subprocess-runtime (local-subprocess-runtime)
  ((forced :initarg :forced :initform nil :accessor scripted-runtime-forced))
  (:documentation
   "A local provider that answers one forced handle when one is set.

The forced handle is how the original's `vi.spyOn(ctx.subprocess, 'spawn')' cases
are expressed: the provider is real everywhere else, and the handle under test is
the one the case built."))

(defmethod subprocess-spawn ((runtime scripted-subprocess-runtime) spec)
  (let ((forced (scripted-runtime-forced runtime)))
    (if forced forced (call-next-method))))

(defun setup-scripted (handle &optional overrides)
  "A context whose subprocess provider answers HANDLE for every spawn.

Answers (VALUES CTX BASH)."
  (let ((ctx (host:make-context)))
    (let ((runtime (make-instance 'scripted-subprocess-runtime
                                  :internals (list :spill-dir *spill-dir*))))
      (setf (scripted-runtime-forced runtime) handle)
      (mount-native-subprocess ctx runtime))
    (mount-bash-local ctx :configuration (apply #'config overrides))
    (values ctx (shell-of ctx))))

(defmacro with-scripted ((ctx bash handle-form) &body body)
  "Run BODY over a deployment whose provider answers HANDLE-FORM for every spawn."
  `(multiple-value-bind (,ctx ,bash) (setup-scripted ,handle-form (config))
     (declare (ignorable ,ctx ,bash))
     (unwind-protect (progn ,@body)
       (ignore-errors (host:fiber-dispose (host:context-fiber ,ctx))))))

(defun make-fake-handle (&key stdout stderr failure outcome)
  "A handle whose collected readers answer STDOUT and STDERR."
  (make-instance 'fake-handle
                 :failure failure
                 :outcome outcome
                 :collected (list :stdout (make-instance 'fake-reader :text (or stdout ""))
                                  :stderr (make-instance 'fake-reader :text (or stderr "")))))

;;; ---------------------------------------------------------------------------
;;; The settings deployment
;;; ---------------------------------------------------------------------------

(defun boot-settings (&key (with-settings t) (config (config)))
  "Mount the provider (optionally), the settings provider, then the executor.

Answers (VALUES CTX SETTINGS BASH SETTINGS-FIBER EXECUTOR-FIBER)."
  (let* ((ctx (host:make-context)))
    (make-native-subprocess ctx :spill-dir *spill-dir*)
    (multiple-value-bind (settings settings-fiber)
        (if with-settings
            (mount-native-settings ctx)
            (values nil nil))
      (multiple-value-bind (executor executor-fiber)
          (mount-bash-local ctx
                            :configuration config
                            :settings settings
                            :context ctx)
        (declare (ignore executor))
        (values ctx
                settings
                (shell-of ctx)
                settings-fiber
                executor-fiber)))))

(defmacro with-settings-deployment ((ctx settings bash settings-fiber executor
                                     &key (with-settings t) (config nil)) &body body)
  `(multiple-value-bind (,ctx ,settings ,bash ,settings-fiber ,executor)
       (boot-settings :with-settings ,with-settings :config (or ,config (config)))
     (declare (ignorable ,ctx ,settings ,bash ,settings-fiber ,executor))
     (unwind-protect (progn ,@body)
       (ignore-errors (host:fiber-dispose (host:context-fiber ,ctx))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, and removes the scratch tree the run
created."
  (let ((*counter* 0)
        (*scratch-dirs* '())
        (*spill-dir* (make-scratch-dir "dsh-bash-local-spill-"))
        (passed nil)
        (leaked 0))
    (setf *scratch-dirs* (list *spill-dir*))
    (unwind-protect
         (progn
           (let ((results (run 'bash-local-suite)))
             (setf passed (results-status results))
             (explain! results))
           (format t "~&~:[FAILED~;PASSED~]: Harness local bash executor Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness local bash executor test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked)))
      (when (plusp leaked)
        (error "~d scratch dir(s) could not be removed" leaked)))))
