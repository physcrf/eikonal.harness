;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   `stubAgent' is a real agent, not an interface cast
;;;;     The original's `stubAgent(id, delegationDepth)' casts an object literal
;;;;     with `id' and a `session' header to `Agent'.  Here `Agent' is a class
;;;;     whose registry entry validates that the agent id equals its session id,
;;;;     so the stub is a real AGENT over a detached session of the same id — the
;;;;     construction EIKONAL.HARNESS.CORE.AGENT's own tests use.  The `delegationDepth'
;;;;     header only distinguished durable lineage there; runtime ownership is
;;;;     what the registry reads, so a stub states identity and ownership by how
;;;;     it is entered.
;;;;   The registry is a constructor argument, not a reflected lookup
;;;;     `ctx.agents' was a service lookup the seam made at call time.  The
;;;;     native service takes the live registry instance as a constructor
;;;;     argument, so a fixture that needs one mounts it first and resolves it
;;;;     with HOST-SERVICE; an agentless fixture passes NIL, which is the
;;;;     `undefined' the original's lookup answered when nothing provided it.
;;;;   The service is mounted as a native service
;;;;     The original loads the Cordis plugin `user-question-service'.  Here
;;;;     MOUNT-USER-QUESTIONS constructs USER-QUESTION-SERVICE from the
;;;;     registration context and the registry instance, and mounts it through
;;;;     the compat bridge with `:provide nil': the test keeps the instance
;;;;     instead of reading it from a context key, which is what a deployment
;;;;     row's `:provide' alist would publish it under.

(in-package #:eikonal.harness.native.user-questions/tests)

(def-suite user-questions-suite
  :description "The user-questions capability seam: validation and the scoped answerer waterfall.")

(in-suite user-questions-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun ask-code (thunk)
  "The user-questions code THUNK refused with, or NIL when it answered."
  (let ((condition (signalled-condition thunk)))
    (and condition (user-question-error-code condition))))

(defun code-is (expected thunk)
  "Whether THUNK refused with the code EXPECTED.

The code is a plain string, and no caller may rely on its identity, so the
comparison is EQUAL rather than EQ."
  (equal expected (ask-code thunk)))

(defun same (a b)
  "Whether A and B hold the same JSON data.

EIKONAL.HARNESS.UTIL.VALUES' comparison is what the original's `toEqual' is: `equal' would
compare a plist's vectors by identity, and the answer and request shapes are
full of them."
  (deep-equal-json a b))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber.

Cordis records a startup failure on the fiber instead of signalling out of the
load, so a case that means to observe the failure calls FIBER-AWAIT, which
rethrows it."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defvar *services* (make-hash-table :test 'eq)
  "The native user-questions service mounted per context.

A `:provide nil' mount publishes nothing back to the tree, so the fixture that
constructed the instance is what remembers it; the table is keyed by the context,
which is what a deployment root would be.")

(defun mount-user-questions (ctx &key agents)
  "Mount the native user-questions service over CTX, answering the instance.

AGENTS is the live agent registry the service validates a supplied caller
against, or NIL for the agentless composition.  The bridge provides nothing back
to the tree, because the fixture keeps the instance; a deployment row provides it
under +USER-QUESTIONS-SERVICE-NAME+ instead."
  (let ((service (make-user-question-service :context ctx :agents agents)))
    (setf (gethash ctx *services*) service)
    (load-plugin ctx 'native-context-plugin
                 (list :services (list service) :provide nil))
    service))

(defun mounted ()
  "Mount the user-questions service on a fresh context, answering CTX.

No agent registry is mounted: a request with no agent needs no registry, which is
the composition every agentless case here uses."
  (let ((ctx (make-context)))
    (mount-user-questions ctx)
    ctx))

(defun mounted-with-registry ()
  "Mount the agent registry and the user-questions service on a fresh context."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (load-plugin ctx 'agent-registry)
    (mount-user-questions ctx :agents (host-service ctx +agents-service-name+))
    ctx))

(defun service-of (ctx)
  "The user-questions service CTX provides, read by the name a consumer would use.

The fixture's table is consulted first, because a `:provide nil' mount publishes
nothing; HOST-SERVICE is the production read a deployment row provides."
  (or (gethash ctx *services*)
      (host-service ctx +user-questions-service-name+)))

(defun registry-of (ctx)
  "The live agent registry CTX provides, read by the name a consumer would use."
  (host-service ctx +agents-service-name+))

;;; ---------------------------------------------------------------------------
;;; Agents
;;; ---------------------------------------------------------------------------
;;; Upstream's fake agent is an object literal; a real agent is a class, so the
;;; stub is an instance of it.  Its registry entry requires the agent id to equal
;;; the session id, which is why the stub mints a session of the same id.

(defun stub-agent (id)
  "One live agent named ID over a fresh detached session of the same id."
  (make-instance 'agent :id id :session (session-create id) :inbox nil :ctx nil))

;;; ---------------------------------------------------------------------------
;;; Answerers and requests
;;; ---------------------------------------------------------------------------
;;; The original's `provider' returns an object with `seen' and `ask'; here the
;;; two are returned as multiple values, since a closure cannot grow a mutable
;;; field a caller reads back.

(defun make-provider (&optional (answer "approved"))
  "An answerer that answers every question with ANSWER.

Answers (VALUES ANSWERER SEEN), where ANSWERER is the listener body and SEEN is a
reader of the requests it saw, oldest first."
  (let ((seen '()))
    (values
     (lambda (request)
       (push request seen)
       (list :answers
             (map 'vector
                  (lambda (question)
                    (list :id (getf question :id) :selected (vector answer)))
                  (getf request :questions))))
     (lambda () (nreverse seen)))))

(defun register-answerer (ctx answerer)
  "Register ANSWERER as a `user-questions/request' listener, answering the disposer.

The original's `registerAnswerer': the listener forwards the request to the
answerer and returns its answer, delegating to nothing."
  (context-on ctx 'user-questions/request
              (lambda (request next)
                (declare (ignore next))
                (funcall answerer request))))

(defun ask (ctx request)
  "Ask REQUEST through CTX's service."
  (user-question-service-ask (service-of ctx) request))

(defun questions-request (&rest overrides)
  "A one-question request, with OVERRIDES winning over the defaults.

Appending the defaults puts the overrides first, and GETF reads the first
occurrence."
  (append overrides
          (list :questions (vector (list :id "confirm" :question "Proceed?")))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests user-questions-suite "Harness native user-questions service")
