;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   `stubAgent' is a real agent, not an interface cast
;;;;     The original's `stubAgent(id, delegationDepth)' casts an object literal
;;;;     with an `id' and a `session' header to `Agent'.  Here `Agent' is a class
;;;;     whose registry entry validates that the agent id equals its session id,
;;;;     so the stub is a real AGENT over a detached session of the same id — the
;;;;     construction EIKONAL.HARNESS.NATIVE.USER-QUESTIONS's own tests use.  The
;;;;     `delegationDepth' header only distinguished durable lineage there; runtime
;;;;     ownership is what the registry reads, so a stub states identity and
;;;;     ownership by how it is entered.
;;;;
;;;;   The request the provider sees is a keyword-keyed plist
;;;;     A `user-questions/request' listener receives the seam's request shape,
;;;;     which is keyword-keyed, so the cases read it with GETF rather than by
;;;;     property access — the single-field difference being `multi-select' for
;;;;     the wire's `multi_select'.

(in-package #:eikonal.harness.native.tool-ask-user/tests)

(def-suite tool-ask-user-suite
  :description "The model-facing ask_user_question tool: its schema, its projection of the seam's answers, and its failure pass-through.")

(in-suite tool-ask-user-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))


(defun mount-user-questions (ctx &key agents)
  "Mount the native user-questions seam over CTX and answer its fiber.

The service takes the registration context and the live agent registry as
constructor arguments and is provided under the consumer-visible name, so the
tool's lookup meets the object the production tree gives it."
  (plug ctx 'eikonal.harness.native.compat:native-context-plugin
        (list :services
              (list (make-user-question-service :context ctx :agents agents))
              :provide (list (cons :user-question-service
                                   +user-questions-service-name+)))))

(defun mount-ask-user (ctx)
  "Mount the native ask_user_question tool over the mounted seam."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-ask-user:make-ask-user-tool-service
                :registry (cordis:context-get ctx +tool-runtime-service-name+)
                :context ctx
                :questions (cordis:context-get ctx +user-questions-service-name+)))
         :provide nil)))

(defun mounted ()
  "Mount the deployment the tool runs inside, answering the root context.

The order is the spec's: the agent registry, the prompt registry, the tool
registry (which injects the prompt registry), the user-questions seam, and the
tool itself (which injects the tool registry and the seam)."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-user-questions ctx :agents (cordis:context-get ctx +agents-service-name+))
    (mount-ask-user ctx)
    ctx))

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun agents-of (ctx)
  "The agent registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +agents-service-name+))

;;; ---------------------------------------------------------------------------
;;; Agents over real sessions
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

(defun record-answerer (answerer)
  "Wrap ANSWERER, answering (VALUES LISTENER SEEN).

SEEN reads the requests the listener saw, oldest first.  The two are returned as
multiple values because a closure cannot grow a mutable field a caller reads back
the way the original's `{ seen, ask }' object does."
  (let ((seen '()))
    (values
     (lambda (request)
       (push request seen)
       (funcall answerer request))
     (lambda () (nreverse seen)))))

(defun make-answerer (&optional (answer "ok"))
  "An answerer that echoes every question's id with the one choice ANSWER."
  (record-answerer
   (lambda (request)
     (list :answers
           (map 'vector
                (lambda (question)
                  (list :id (getf question :id) :selected (vector answer)))
                (getf request :questions))))))

(defun register-answerer (ctx answerer)
  "Register ANSWERER as a `user-questions/request' listener, answering the disposer.

The original's `registerQuestionAnswerer': the listener forwards the request to
the answerer, delegating to nothing."
  (cordis:context-on ctx 'user-questions/request
                     (lambda (request next)
                       (declare (ignore next))
                       (funcall answerer request))))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun call (ctx name args &key agent (signal nil))
  "Execute NAME through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "call-~d" *call-counter*)
                 :name name
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when agent (list :agent agent)))))

(defun text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun schema-of (ctx name)
  "The model-facing schema CTX registers under NAME, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun keys-of (plist)
  "The wire keys of PLIST, as strings."
  (loop for (key) on plist by #'cddr collect key))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-ask-user-suite "Harness model-facing ask_user_question tool Common Lisp port")
