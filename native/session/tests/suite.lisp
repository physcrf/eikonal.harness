;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.native.session/tests)

(def-suite session-suite
  :description "The event-sourced session log: surface, derivation, store, and fork.")

(in-suite session-suite)

;;; ---------------------------------------------------------------------------
;;; Messages
;;; ---------------------------------------------------------------------------
;;; The originals build these through `createUserMessage' and friends; the
;;; constructors are the same ones, and the helpers only fix the shapes the
;;; session tests care about.

(defun text-block (text)
  "One text content block holding TEXT."
  (list :type :text :text text))

(defun user-text (text &key plugin)
  "A user-role message holding TEXT.

With PLUGIN the message is attributed to that plugin, which is how injected
context is spelled and how a test tells it apart from a human prompt."
  (encode-message
   (create-user-message (vector (text-block text))
                        (if plugin
                            (list :kind :plugin :plugin plugin)
                            (list :kind :user)))))

(defun assistant-text (text &optional (provider "mock") (model "mock"))
  "An assistant message holding TEXT, attributed to PROVIDER/MODEL."
  (encode-message (create-assistant-message (vector (text-block text)) provider model)))

(defun empty-assistant ()
  "An assistant message with no content, which exists only to host usage."
  (encode-message (create-assistant-message (vector) "mock" "mock")))

(defun tool-text (call-id text &optional error-p)
  "A tool-result message for CALL-ID holding TEXT."
  (create-tool-result-message call-id (vector (text-block text)) error-p))

;;; ---------------------------------------------------------------------------
;;; Appending
;;; ---------------------------------------------------------------------------

(defun append-user (session text &key plugin)
  "Append one user-role message to SESSION and answer the event."
  (session-append session :user/message (user-text text :plugin plugin)
                  :surface-op :append))

(defun append-assistant (session text &key (turn 1) (step 1))
  "Append one assistant message to SESSION and answer the event."
  (session-append session :assistant/message
                  (list :turn turn :step step :stream (vector)
                        :message (assistant-text text))
                  :surface-op :append))

(defun append-closed-turn (session turn &optional text)
  "Append a whole completed turn to SESSION: start, one user message, end."
  (session-append session :turn/start (list :turn turn))
  (when text (append-user session text))
  (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))

(defun append-open-turn (session turn &optional text)
  "Append a turn to SESSION that never closes."
  (session-append session :turn/start (list :turn turn))
  (when text (append-user session text)))

(defun last-event (session)
  "SESSION's last logged event, or NIL for an empty log."
  (session-at session (1- (session-next-seq session)) :decode nil))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches most of its failures by message, because the ones that are
not a typed error carry no class to match; the same report is what this port can
match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun fork-error-code (thunk)
  "Call THUNK, answering the code of the SESSION-FORK-ERROR it signalled.

Answers NIL when THUNK did not signal one, which is how a test tells a typed fork
rejection from a plain error."
  (handler-case (progn (funcall thunk) nil)
    (session-fork-error (condition) (session-fork-error-code condition))
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; The store
;;; ---------------------------------------------------------------------------
;;; The native store is constructed against the surrounding tree, so the
;;; composition states the rule once.  The store has no host dependency — every
;;; entry point that needs a context takes the caller's — so the rule names the
;;; class and nothing else.

(define-hosted-service session-store (host config))

(defun mount-store ()
  "Mount a session store on a fresh context and answer (VALUES CTX STORE)."
  (let ((ctx (make-context)))
    (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list :session-store)
           :provide (list (cons :session-store +sessions-service-name+))))
    (let ((store (host-service ctx +sessions-service-name+)))
      (unless store (error "the session store did not mount"))
      (values ctx store))))

(defun store-of (ctx)
  "The session store mounted on CTX, under the store's own consumer-visible key."
  (host-service ctx +sessions-service-name+))

(defun in-plugin (ctx thunk)
  "Run THUNK inside a plugin under CTX, answering the plugin's fiber.

THUNK receives the plugin's own context.  A service provided by a sibling plugin
is not visible from there: Cordis walks the fiber chain and the root is where an
unrestricted read happens, so a test that needs the store resolves it from CTX
and passes it in."
  (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner config)
                        (declare (ignore config))
                        (funcall thunk inner))))

(defun event-name-p (name expected)
  "Whether NAME is the event EXPECTED names.

Cordis keys listeners by the event name's string, so a symbol from another
package reaches the same listeners as the framework's own — and comparing the two
symbols with EQ would not."
  (string-equal (string name) (string expected)))

(defun create-session (ctx &optional id options)
  "Create a session through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id options))

;;; ---------------------------------------------------------------------------
;;; Scopes
;;; ---------------------------------------------------------------------------

(defun mint-scope (ctx key)
  "Mint a scope under CTX, the way the original's test helper mounts one.

The scope is built from a host plugin's own context, so it inherits that plugin's
dependency API rather than the root's."
  (let ((scope nil))
    (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner config)
                          (declare (ignore config))
                          (setf scope (create-scope inner key))))
    scope))

(defun scope-key-of (scope)
  "The opaque key SCOPE was minted with."
  (scope-of (scope-ctx scope)))

;;; ---------------------------------------------------------------------------
;;; Warnings
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink and a child context shares it; replacing
the sink also resets the observation, so each test reads only its own lines."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun recorded-warnings ()
  "The warnings the current test's sink recorded, oldest first."
  (nreverse *warnings*))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests session-suite "Native harness session log and store service")
