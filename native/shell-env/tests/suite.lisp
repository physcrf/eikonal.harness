;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixture mounts the native service through the compat bridge with
;;;; `:provide nil', which is the shape a deployment row gives a service that
;;;; publishes nothing to its siblings.  The service takes only its registration
;;;; context and the row's configuration, so no dependency is resolved with
;;;; HOST-SERVICE; the native context the bridge owns is what starts and stops
;;;; the service, and the fixture keeps the instance it constructed.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The registry is a mounted native service, not a freshly constructed
;;;;     Cordis service.  REGISTRY therefore mounts one on a fresh context, and
;;;;     the disposal case disposes the mount fiber: DEACTIVATE runs the service's
;;;;     disposer stack in reverse, which is the native lifetime's counterpart of
;;;;     the plugin fiber's effect unwind.
;;;;
;;;;   Contributors are reclaimed by the service, not by the caller's fiber
;;;;     The original's REGISTER installs a context effect on the registry's own
;;;;     context.  The native REGISTER keeps the same disposer on the service and
;;;;     answers it, so either the explicit call or DEACTIVATE withdraws it.  The
;;;;     legacy registration path keeps the effect-scoped behaviour through the
;;;;     bridge at the end of the source file.

(in-package #:eikonal.harness.native.shell-env/tests)

(def-suite shell-env-suite
  :description "The shell environment registry: built-in facts, contributor ownership and validation, collection ordering, service-scoped disposal, and the explicit disposer contract.")

(in-suite shell-env-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun has-key-p (environment key)
  "Whether ENVIRONMENT states KEY, as `toHaveProperty' does upstream.

A member that is present is not the same as one holding NIL, which is what an
absent contributor value turns on."
  (and (assoc key environment :test #'string=) t))

;;; ---------------------------------------------------------------------------
;;; Executions
;;; ---------------------------------------------------------------------------

(defun agent-session-id (session-id)
  "An agent over a fresh session named SESSION-ID.

The original's `execution(sessionId)' literal agent; a class is what an interface
is here, so it is an AGENT instance."
  (make-instance 'agent
                 :id session-id
                 :session (session-create session-id)
                 :inbox nil))

(defun execution (&optional session-id)
  "A tool execution, agentless when SESSION-ID is NIL.

The agent member is STATED only when a session id was supplied, which is what the
registry's presence test reads."
  (if session-id
      (list :agent (agent-session-id session-id))
      (list :token :bash-env-test :name "bash")))

;;; ---------------------------------------------------------------------------
;;; Contributors
;;; ---------------------------------------------------------------------------

(defun contributor (name variables resolve)
  "A contributor declaration, as SHELL-ENV-REGISTRY-REGISTER reads it."
  (list :name name :variables variables :resolve resolve))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-native-shell-env (ctx &key config)
  "Mount the native shell-env service over CTX and answer (VALUES SERVICE FIBER).

The instance is constructed from the row's configuration and mounted through the
compat bridge with `:provide nil': the tree row maps the native name onto
+SHELL-ENV-SERVICE-NAME+ through the adapter's `:provide' alist, so the fixture
keeps the instance it built rather than reading it back from a context key.  A
refused configuration fails the bridge's activation, so the fiber carries the
reason."
  (let ((service (make-shell-env-service :context ctx :configuration config)))
    (let ((fiber (cordis:context-plugin
                  ctx 'native-context-plugin
                  (list :services (list service) :provide nil))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      (values service fiber))))

(defun registry (&optional config)
  "A registry mounted on a fresh context."
  (mount-native-shell-env (cordis:make-context) :config config))

;;; ---------------------------------------------------------------------------
;;; The ambient home override
;;; ---------------------------------------------------------------------------

(defmacro with-ambient-dsh-home ((value) &body body)
  "Run BODY with `$DSH_HOME' set to VALUE, restoring the previous environment.

A NIL VALUE unsets the variable, which is how the default-home branch is observed."
  `(let ((previous (sb-posix:getenv +eikonal.harness.home-env+)))
     (unwind-protect
          (progn (if ,value
                     (sb-posix:setenv +eikonal.harness.home-env+ ,value 1)
                     (sb-posix:unsetenv +eikonal.harness.home-env+))
                 ,@body)
       (if previous
           (sb-posix:setenv +eikonal.harness.home-env+ previous 1)
           (sb-posix:unsetenv +eikonal.harness.home-env+)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests shell-env-suite "Harness shell environment registry Common Lisp port")
