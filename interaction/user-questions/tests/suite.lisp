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
;;;;
;;;;   The registry is read back through reflection
;;;;     `ctx.agents' is a service lookup; the port reads the same service with
;;;;     CORDIS:REFLECT-GET, which answers NIL when nothing provides it.

(in-package #:eikonal.harness.interaction.user-questions/tests)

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

(defun mounted ()
  "Mount the user-questions service on a fresh context, answering CTX.

No agent registry is mounted: a request with no agent needs no registry, which is
the composition every agentless case here uses."
  (let ((ctx (make-context)))
    (load-plugin ctx 'user-question-service)
    ctx))

(defun mounted-with-registry ()
  "Mount the agent registry and the user-questions service on a fresh context."
  (let ((ctx (make-context)))
    (load-plugin ctx 'agent-registry)
    (load-plugin ctx 'user-question-service)
    ctx))

(defun service-of (ctx)
  "The user-questions service CTX provides, read by the name a consumer would use."
  (context-get ctx +user-questions-service-name+))

(defun registry-of (ctx)
  "The live agent registry CTX provides, read by the name a consumer would use."
  (context-get ctx +agents-service-name+))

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

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'user-questions-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness user-questions Common Lisp port~%" passed)
    (unless passed
      (error "The harness user-questions test suite failed."))
    passed))