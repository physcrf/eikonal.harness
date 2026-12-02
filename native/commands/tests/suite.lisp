;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   A detached session is enough to stand in for `ctx.sessions.create'
;;;;     The original's `mintAgentScope' creates the session through the store so
;;;;     its log has a carrier.  The executor only ever appends to the log and the
;;;;     cases only ever read it, so SESSION-CREATE's detached session is the same
;;;;     subject with one less service in the fixture.
;;;;   A definition and a descriptor are plists with string keys
;;;;     `command()' builds the original's object literal; here it is a plist keyed
;;;;     by the original's own field names, and the handlers answer a
;;;;     CommandResult plist with keyword keys.
;;;;   The registry is mounted as a native service
;;;;     The original loads the Cordis plugin `command-runtime'.  Here
;;;;     MOUNT-COMMANDS constructs COMMAND-RUNTIME-SERVICE from the attachment
;;;;     store HOST-SERVICE resolves and the host's warning sink, and mounts it
;;;;     through the compat bridge with `:provide nil': the test keeps the
;;;;     instance instead of reading it from a context key.  A `mounted' that
;;;;     needs an attachment store composes it first, because the store is a
;;;;     constructor argument.
;;;;   The agent scope is minted directly
;;;;     The original's `mintAgentScope' makes the scope a command-injected child
;;;;     so the scope can see the registry.  The native registry takes the
;;;;     registration context as an argument, so CREATE-SCOPE's own context is
;;;;     enough; its key is still the agent.

(in-package #:eikonal.harness.native.commands/tests)

(def-suite commands-suite
  :description "The native human-command registry: parsing, registration scoping, listing, execution, and command attachments.")

(in-suite commands-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The failures carry a class to match, but the report is what the ported cases
name — the same reason the original matches by message."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun wire-field (plist key)
  "PLIST's KEY, read the way the registry reads a wire object.

A definition and a descriptor are keyed by wire field names, so their keys are
strings and GETF cannot read them; JSON-OBJECT-FIELD matches with EQUAL and
serves keyword-keyed plists as well."
  (json-object-field plist key))

(defun key-present-p (plist key)
  "Whether PLIST states KEY as one of its own keys.

Mirrors the source's own presence test, so a member whose value is NIL is told
apart from an absent member."
  (nth-value 1 (json-object-field plist key)))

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

(defvar *runtimes* (make-hash-table :test 'eq)
  "The native command registry mounted per context.

A `:provide nil' mount publishes nothing back to the tree, so the fixture that
constructed the instance is what remembers it; the table is keyed by the context,
which is what a deployment root would be.")

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The service names no Cordis logger: this is the host's warning sink, exactly as
the compat bridge's LISTENER-CAPABILITY is the host's listener sink."
  (let ((logger (context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'logger-warn logger control arguments))))

(defun mount-commands (ctx)
  "Mount the native command registry over CTX's services.

The attachment store is the instance HOST-SERVICE resolves — absent in a
deployment that composes none, which the executor answers with an error result.
The bridge provides nothing back to the tree, because the fixture keeps the
instance; a deployment row provides it under +COMMANDS-SERVICE-NAME+ instead.
Answers the constructed service."
  (let ((service (make-command-runtime-service
                  :context ctx
                  :attachments (handler-case
                                   (host-service ctx +attachments-service-name+)
                                 (error () nil))
                  :warn (warn-capability ctx))))
    (setf (gethash ctx *runtimes*) service)
    (load-plugin ctx 'native-context-plugin
                 (list :services (list service) :provide nil))
    service))

(defun mounted (&key store)
  "Mount the session store and the native command registry on a fresh context.

STORE, when supplied, is called with the fresh context before the registry is
constructed: the attachment store is a constructor argument, so a case that
needs one composes it first and then reads it back through STORE-OF."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (when store (funcall store ctx))
    (mount-commands ctx)
    ctx))

(defun runtime-of (ctx)
  "The command registry CTX mounts.

The fixture's table is consulted first, because a `:provide nil' mount publishes
nothing; HOST-SERVICE is the production read a deployment row provides."
  (or (gethash ctx *runtimes*)
      (host-service ctx +commands-service-name+)))

;;; ---------------------------------------------------------------------------
;;; Agents and scopes
;;; ---------------------------------------------------------------------------

(defun agent-for (session)
  "A live agent over SESSION, with the members this module never reads defaulted."
  (make-instance 'agent :id (session-id session) :session session
                       :inbox nil :ctx nil))

(defun bare-agent (id)
  "An agent with only the identity the registry reads, as the original casts `{ id }'."
  (make-instance 'agent :id id :session nil :inbox nil :ctx nil))

(defun mint-agent-scope (ctx name)
  "Mint a live agent and the scope whose key is it.

Answers (VALUES AGENT SCOPED-CTX SCOPE).  The scope is a child of CTX and its key
is AGENT, so a definition registered through its context lands in the agent's own
layer; the native registry takes that context as a register argument."
  (let* ((session (session-create name))
         (agent (agent-for session))
         (scope (create-scope ctx agent)))
    (values agent (scope-ctx scope) scope)))

(defun register-command (runtime ctx definition)
  "Register DEFINITION through CTX, answering the effect disposer."
  (command-runtime-register runtime ctx definition))

;;; ---------------------------------------------------------------------------
;;; Definitions
;;; ---------------------------------------------------------------------------

(defun command (name &optional (text (format nil "ran:~a" name)))
  "A minimal valid definition, the original's `command()' helper."
  (list "name" name
        "description" (format nil "command ~a" name)
        "handler" (lambda (invocation)
                    (declare (ignore invocation))
                    (list :kind :success :text text))))

(defun accepting (handler)
  "A definition declaring image/file attachment acceptance, as `accepting' does."
  (list "name" "vision"
        "description" "accepts attachments"
        "input" (list "hint" "<objective>" "attachments" t)
        "handler" handler))

;;; ---------------------------------------------------------------------------
;;; Reading the log
;;; ---------------------------------------------------------------------------

(defun names (descriptors)
  "The `name' of every DESCRIPTOR, in order."
  (map 'list (lambda (descriptor) (wire-field descriptor "name")) descriptors))

(defun lifecycle-of (agent)
  "The lifecycle slice of AGENT's log, boundary markers stripped."
  (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
        when (member (event-type event) '(:command/run :command/done) :test #'eq)
          collect (list :type (event-type event) :data (event-data event))))

(defun event-types (session)
  "The types of SESSION's events, in order."
  (map 'list #'event-type (session-events session 0 nil :decode nil)))

;;; ---------------------------------------------------------------------------
;;; Warnings
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*.

The sink is reset here, so each test reads only the warnings it caused."
  (setf *warnings* '())
  (logger-service-add-exporter
   ctx
   (make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) +log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun recorded-warnings ()
  "The warnings the current test's sink recorded, oldest first."
  (nreverse *warnings*))

(defun warned-about (fragment)
  "Whether the current test's sink recorded a warning naming FRAGMENT."
  (some (lambda (text) (search fragment text)) (recorded-warnings)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests commands-suite "Harness human-command registry Common Lisp port")
