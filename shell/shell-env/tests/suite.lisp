;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.shell.shell-env/tests)

(def-suite shell-env-suite
  :description "The shell environment registry: built-in facts, contributor ownership and validation, collection ordering, effect-scoped disposal, and the explicit disposer contract.")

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

(defun registry (&optional config)
  "A registry mounted on a fresh context."
  (make-instance 'shell-env-registry :ctx (cordis:make-context) :config config))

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

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'shell-env-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness shell environment registry Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness shell environment registry test suite failed."))
    passed))