;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A recording fake `ctx.sandbox' makes wrapping, policy hand-off, fail-closed
;;;; propagation, classification, and fact stamping deterministic; the local
;;;; subprocess provider and bash are real.  A fake provider is still a real
;;;; NATIVE.SANDBOX:SANDBOX-PROVIDER subclass, so it registers as the `sandbox'
;;;; service and the executor consults it exactly as it consults the shipped one.
;;;;
;;;; Difference from the source suite:
;;;;
;;;;   The executor is constructed with its dependencies and mounted as a native service
;;;;     The source loaded the Cordis plugin `sandbox-bash-executor', whose
;;;;     base class resolved `ctx.subprocess', `ctx.sandbox', and `ctx.sandboxPolicy'
;;;;     and registered itself under the inherited `shell' name.  Here the fixture
;;;;     resolves those instances with HOST-SERVICE, constructs
;;;;     MAKE-SANDBOX-BASH-EXECUTOR from them and the row's configuration, and
;;;;     mounts it through NATIVE-CONTEXT-PLUGIN with a `:provide' alist that maps
;;;;     its own service key onto the shell seam's exact key — what
;;;;     MOUNT-NATIVE-SHELL centralizes.  A consumer's HOST-SERVICE read and
;;;;     protocol calls meet the same object production code would; disposing the
;;;;     mount's fiber withdraws the key and stops the native context.

(in-package #:eikonal.harness.native.bash-sandbox/tests)

(def-suite bash-sandbox-suite
  :description "The sandbox-consuming bash executor: provider hand-off, fail-closed propagation, classification, and result facts.")

(in-suite bash-sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so an argv would never match;
strings it already compares character by character, so only vectors and conses
recurse."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun wait-until (predicate &key (seconds 20))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *counter* 0 "Makes every scratch name this run mints distinct.")
(defvar *scratch-dirs* '() "Scratch directories this run created.")
(defvar *spill-dir* nil "The spill directory the whole run shares.")

(defun %suffix ()
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-bash-sandbox-"))
  (loop with base = (string-right-trim (list #\/) (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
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

(defun remove-scratch (path)
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; The fake sandbox provider
;;; ---------------------------------------------------------------------------

(defparameter +unix-signatures+ #("read-only file system" "permission denied")
  "The Linux file-denial dialect the fake wraps carry.")

(defparameter +runner-failure+
  #((:fatal-signatures #("fake-runner: ")))
  "The runner-failure rule the fake wraps carry.")

(defun passthrough (argv)
  "A passthrough wrap: the caller's argv unchanged, asserted full."
  (list :argv (copy-seq argv) :enforcement :full
        :denial-signatures +unix-signatures+
        :runner-failure-rules +runner-failure+))

(defclass fake-sandbox-provider (sandbox-provider)
  ((calls :initform '() :accessor fake-provider-calls)
   (behavior :initarg :behavior :initform nil :accessor fake-provider-behavior))
  (:documentation
   "A recording `sandbox' provider whose behavior is injectable per case through
its `:BEHAVIOR' constructor argument."))

(defmethod sandbox-confine ((provider fake-sandbox-provider) argv policy
                            &optional signal)
  (declare (ignore signal))
  (push (list :argv (copy-seq argv) :policy policy) (fake-provider-calls provider))
  (let ((behavior (fake-provider-behavior provider)))
    (if behavior (funcall behavior argv policy) (passthrough argv))))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defun shell-of (ctx)
  "The shell executor CTX provides, read through the adapter's lookup."
  (host-service ctx +shell-service-name+))

(defun sandbox-provider-of-ctx (ctx)
  (host-service ctx +sandbox-service-name+))

(defun calls-of (ctx)
  (fake-provider-calls (sandbox-provider-of-ctx ctx)))

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun sandbox-setup (&key (mode :read-only)
                           (workspace-root (bash-sandbox-current-directory))
                           (config '(:grace-ms 200))
                           behavior)
  "A context with the projection registry, the fake provider, the policy, the real
local subprocess provider, and the native executor under test.

The executor's dependencies are resolved with HOST-SERVICE and handed to
MAKE-SANDBOX-BASH-EXECUTOR as constructor arguments, which is the wiring the tree's
hosted rule performs; MOUNT-NATIVE-SHELL then provides the instance under the shell
seam's consumer-visible key.

Answers (VALUES CTX BASH PROVIDER)."
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (host:context-mount-bundle
     ctx
     (list (make-instance 'fake-sandbox-provider
                          :name :fake-sandbox-provider
                          :behavior behavior))
     :provide (list (cons :fake-sandbox-provider +sandbox-service-name+)))
    (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
     ctx (list :mode mode :workspace-root workspace-root))
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess
     ctx :spill-dir *spill-dir*)
    (let* ((provider (host-service ctx +sandbox-service-name+))
           (policy (host-service ctx +sandbox-policy-service-name+))
           (subprocess (host-service ctx +subprocess-service-name+))
           (executor (make-sandbox-bash-executor
                      :subprocess subprocess
                      :sandbox provider
                      :sandbox-policy policy
                      :configuration
                      (eikonal.harness.native.bash-sandbox:make-bash-sandbox-executor-config
                       config))))
      (mount-native-shell ctx executor)
      (values ctx (shell-of ctx) provider))))

(defun call-with-sandbox (arguments body)
  (multiple-value-bind (ctx bash provider) (apply #'sandbox-setup arguments)
    (unwind-protect (funcall body ctx bash provider)
      (ignore-errors (host:fiber-dispose (host:context-fiber ctx))))))

(defmacro with-sandbox ((ctx bash &optional provider) &body body)
  "Bind the deployment with the cases' default arguments, and dispose it."
  `(call-with-sandbox '(:config (:grace-ms 200))
     (lambda (,ctx ,bash ,provider) (declare (ignorable ,ctx ,bash ,provider)) ,@body)))

(defmacro with-sandbox-of ((ctx bash &optional provider) arguments &body body)
  "Bind the deployment over ARGUMENTS, and dispose it."
  `(call-with-sandbox ,arguments
     (lambda (,ctx ,bash ,provider) (declare (ignorable ,ctx ,bash ,provider)) ,@body)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report, and remove the scratch tree the run created."
  (let ((*counter* 0)
        (*scratch-dirs* '())
        (*spill-dir* (make-scratch-dir "dsh-bash-sandbox-spill-"))
        (passed nil)
        (leaked 0))
    (unwind-protect
         (progn
           (let ((results (run 'bash-sandbox-suite)))
             (setf passed (results-status results))
             (explain! results))
           (format t "~&~:[FAILED~;PASSED~]: Harness sandbox bash executor Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness sandbox bash executor test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked)))
      (when (plusp leaked)
        (error "~d scratch dir(s) could not be removed" leaked)))))
