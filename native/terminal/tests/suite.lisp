;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The original drives the service through a stub agent whose context is a
;;;; bare `ctx.plugin(() => {})' scope and a stub backend whose session is a
;;;; hand-written `TerminalBackendSession'.  Both are classes here, because both
;;;; are interfaces a provider satisfies by implementing members.

(in-package #:eikonal.harness.native.terminal/tests)

(def-suite terminal-suite
  :description "The owner-scoped PTY session registry: backend registration, publication, ownership fencing, interaction, and disposal.")

(in-suite terminal-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose
;;; type specifier SBCL evaluates, so a case that writes a bare condition name
;;; there compiles a variable reference and fails as an unbound variable.  These
;;; three take the condition as a value and are the ones the rest of the checkout
;;; already uses.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The refusal is what this port matches by, which is what lets a case read the
wording a surface would render without pinning it to a condition class."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun plist-states-p (plist key)
  "Whether PLIST states KEY as one of its own keys.

A member that is present is not the same as a member that holds NIL, which is
what the snapshot's optional `name' and `pid' turn on."
  (loop for tail on plist by #'cddr
        thereis (eq (car tail) key)))

;;; ---------------------------------------------------------------------------
;;; The service under test
;;; ---------------------------------------------------------------------------

(defun mount-native-terminal (ctx)
  "Mount a fresh native PTY registry over CTX and answer the plugin's fiber.

The source loaded the registry as a Cordis service whose constructor read
`ctx.agents' from the root.  The native registry takes the agent registry as a
constructor argument, so the fixture resolves the mounted instance with
HOST-SERVICE and injects it; the adapter's `:PROVIDE' alist then maps the native
service's own name onto +TERMINALS-SERVICE-NAME+, the key a consumer resolves."
  (let* ((agents (eikonal.harness.native.compat:host-service ctx +agents-service-name+))
         (service (make-terminal-session-service :agents agents))
         (name (eikonal.harness.native.service:service-name service)))
    (unless name
      (error "mount-native-terminal: ~a has no service name" service))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list service)
           :provide (list (cons name +terminals-service-name+))))))

(defun boot ()
  "Mount the agent registry and the PTY service, and answer the root context."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (cordis:context-plugin ctx 'agent-registry)
    (mount-native-terminal ctx)
    ctx))

(defun terminals (ctx)
  "The PTY registry mounted on CTX."
  (eikonal.harness.native.compat:host-service ctx +terminals-service-name+))

(defun agents (ctx)
  "The agent registry mounted on CTX."
  (eikonal.harness.native.compat:host-service ctx +agents-service-name+))

;;; ---------------------------------------------------------------------------
;;; Agents
;;; ---------------------------------------------------------------------------

(defclass stub-agent (agent)
  ((inbox :initform nil)
   (ctx :initarg :ctx :initform nil))
  (:documentation
   "A live agent with the two members the registry reads, plus the rest defaulted.

The original's `stubAgent' object literal; a class is what an interface is here,
so the stub is a subclass.  Its context is an owner scope of its own, which is
what makes the owner-cleanup effect installable and its disposal observable."))

(defclass stub-backend (terminal-backend)
  ((sessions :initform '() :accessor stub-backend-sessions)
   (pid :initarg :pid :initform 123 :accessor stub-backend-pid)
   (motd :initarg :motd :initform "stub ready" :accessor stub-backend-motd))
  (:documentation
   "A backend that answers one fresh stub session per spawn and records them."))

(defclass stub-operation (terminal-send-operation)
  ((result :initform nil :accessor stub-operation-result)
   (failure :initform nil :accessor stub-operation-failure)
   (settled :initform nil :accessor stub-operation-settled))
  (:documentation
   "A callable stand-in for the original's promise-based send operation.

CANCEL is what settles a live one, and a send the backend cannot run is created
already settled with a failure, which is what the original's already-rejected
promise is."))

(defclass stub-session (terminal-backend-session)
  ((closed :initform '() :accessor stub-session-closed)
   (status-value :initform (list :kind :running)
                 :accessor stub-session-status-value)
   (operation :initform nil :accessor stub-session-operation)
   (reject-send :initform nil :accessor stub-session-reject-send)
   (reject-close :initform nil :accessor stub-session-reject-close)
   (close-gate :initform nil :accessor stub-session-close-gate))
  (:documentation
   "A backend session that records its closes and can refuse to close.

CLOSE-GATE is what makes a close observable from inside itself: a synchronous
close has no window a caller could look into, so the only way a record is ever
found already closing is a reentrant call, and the gate is what makes one."))

(defmethod terminal-backend-spawn ((backend stub-backend) spec)
  (declare (ignore spec))
  (let ((session (make-instance 'stub-session
                                :motd (stub-backend-motd backend)
                                :pid (stub-backend-pid backend))))
    (setf (stub-backend-sessions backend)
          (append (stub-backend-sessions backend) (list session)))
    session))

(defmethod terminal-backend-session-start-send ((session stub-session) request)
  (declare (ignore request))
  (let ((operation (make-instance 'stub-operation)))
    (setf (stub-operation-result operation)
          (list :viewport "done"
                :wait-reason :stdin-read
                :session-status (stub-session-status-value session)
                :truncated nil))
    (when (stub-session-reject-send session)
      (setf (stub-operation-failure operation)
            (make-condition 'simple-error :format-control "send failed")
            (stub-operation-settled operation) t))
    (setf (stub-session-operation session) operation)
    operation))

(defmethod terminal-backend-session-read ((session stub-session) request)
  (declare (ignore session))
  (list :text (format nil "~d:~d"
                      (or (terminal-read-request-offset request) 0)
                      (or (terminal-read-request-count request) 0))
        :total-lines 1 :line-begin 0 :line-end 1 :truncated nil))

(defmethod terminal-backend-session-signal ((session stub-session) signal)
  (declare (ignore session))
  (list :delivered t :target-pgid (if (eq signal :sigint) 12 13)))

(defmethod terminal-backend-session-status ((session stub-session))
  (stub-session-status-value session))

(defmethod terminal-backend-session-close ((session stub-session) reason)
  (setf (stub-session-closed session)
        (append (stub-session-closed session) (list reason)))
  (when (stub-session-reject-close session)
    (error "close failed"))
  (let ((gate (stub-session-close-gate session)))
    (when gate
      ;; Cleared before it runs, so the reentrant call it makes cannot reenter
      ;; the gate.
      (setf (stub-session-close-gate session) nil)
      (funcall gate)))
  (setf (stub-session-status-value session)
        (list :kind :exited :exit-code 0 :signal nil))
  (let ((operation (stub-session-operation session)))
    (when operation
      (terminal-send-operation-cancel operation))))

(defmethod terminal-send-operation-done ((operation stub-operation))
  (let ((failure (stub-operation-failure operation)))
    (if failure
        (error failure)
        (stub-operation-result operation))))

(defmethod terminal-send-operation-read-output ((operation stub-operation))
  (declare (ignore operation))
  (list :delta "delta" :truncated nil))

(defmethod terminal-send-operation-cancel ((operation stub-operation))
  (if (stub-operation-settled operation)
      nil
      (progn (setf (stub-operation-settled operation) t) t)))

(defmethod terminal-send-operation-settled-p ((operation stub-operation))
  (stub-operation-settled operation))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun make-backend (&key (type "stub") (pid 123) (motd "stub ready"))
  "One recording stub backend registered under TYPE."
  (make-instance 'stub-backend :type type :pid pid :motd motd))

(defun make-stub-agent (ctx id)
  "A stub agent named ID whose context is a fresh owner scope, and that scope.

The scope is a plugin of its own, which is what the original's
`ctx.plugin(() => {})' scope fiber is: an owner whose disposal is a scope
disposal.  The agent is not published; a case that wants it live registers it."
  (let* ((fiber (cordis:context-plugin ctx (lambda (inner config)
                                             (declare (ignore inner config))
                                             nil)))
         (agent (make-instance 'stub-agent
                               :id id
                               :session (session-create id)
                               :ctx (cordis:fiber-ctx fiber))))
    (values agent fiber)))

(defun register-stub-agent (ctx id)
  "A stub agent named ID, published in CTX's agent registry, and its scope."
  (multiple-value-bind (agent fiber) (make-stub-agent ctx id)
    (agent-registry-register (agents ctx) ctx agent)
    (values agent fiber)))

(defun dispose-scope (fiber)
  "Unload an owner's scope fiber, which is what `scopeFiber.dispose()' does."
  (cordis:fiber-dispose fiber))

;;; ---------------------------------------------------------------------------
;;; A backend that fails in a way no plain provider can
;;; ---------------------------------------------------------------------------

(defclass failing-backend (terminal-backend)
  ((failure :initarg :failure :reader failing-backend-failure))
  (:documentation "A backend whose setup always fails with the stated condition."))

(defmethod terminal-backend-spawn ((backend failing-backend) spec)
  (declare (ignore spec))
  (error (failing-backend-failure backend)))

(defclass cleanup-failing-backend (terminal-backend)
  ((reason :initarg :reason :reader cleanup-failing-backend-reason)
   (cleanup-failure :initarg :cleanup-failure
                    :reader cleanup-failing-backend-cleanup-failure))
  (:documentation
   "A backend whose setup fails while reporting that its cleanup failed too.

The original's stub waits for the caller's cancellation and then rejects with a
`TerminalBackendCleanupError' built from the reason that cancellation carried.
A synchronous spawn cannot be cancelled while it runs, so this stub applies the
cancellation to the signal it was handed and reports the same pair, which is the
state the registry reads when it decides that the caller's reason outranks the
backend's own failure."))

(defmethod terminal-backend-spawn ((backend cleanup-failing-backend) spec)
  (let ((signal (terminal-backend-spawn-spec-signal spec)))
    (when signal
      (abort-signal-abort signal (cleanup-failing-backend-reason backend)))
    (error 'terminal-backend-cleanup-error
           :spawn-error (cleanup-failing-backend-reason backend)
           :cleanup-error (cleanup-failing-backend-cleanup-failure backend))))

(defclass self-disposing-backend (terminal-backend)
  ((service :initarg :service :reader self-disposing-backend-service)
   (owner :initarg :owner :reader self-disposing-backend-owner))
  (:documentation
   "A backend that answers a session after its owner has stopped being live.

The original's stub marks the owner disposed and starts the owner's disposal from
inside the spawn, then answers a session whose close fails.  The port's stub marks
the owner disposed from inside the spawn, which is the fact the registry reads
after the backend answers; the disposal it also started there has to be called by
the case, because a synchronous spawn cannot leave a call outstanding."))

(defmethod terminal-backend-spawn ((backend self-disposing-backend) spec)
  (declare (ignore spec))
  (setf (gethash (self-disposing-backend-owner backend)
                 (eikonal.harness.native.terminal::%disposed-owners
                  (self-disposing-backend-service backend)))
        t)
  (let ((session (make-instance 'stub-session :motd "stub ready" :pid nil)))
    (setf (stub-session-reject-close session) t)
    session))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests terminal-suite "Harness PTY session seam Common Lisp port")
