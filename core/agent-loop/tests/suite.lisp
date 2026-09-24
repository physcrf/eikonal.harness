;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A session store, a projection registry, and the inbox facade the upstream
;;;; cases build their subjects out of.  The registry is mounted separately from
;;;; the store on purpose: one case populates a session BEFORE the registry exists,
;;;; so the reconstruction is what reads the log.

(in-package #:dsh.core.agent-loop/tests)

(def-suite agent-loop-suite
  :description "The agent loop's projection layer: the two surface-message folds and the durable inbox projection and facade.")

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL compares conses pairwise but takes general vectors by identity, so a state
or message holding an array would never match a literal one.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL."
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

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and haystack (search needle haystack) t))

(defun field (object name)
  "NAME's value in the wire object OBJECT."
  (json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defparameter +owned-source+ "@deepseek-ai/dsh-system-prompt"
  "The plugin both projected messages are attributed to.

Spelled literally here rather than read from the module, as the upstream suites
spell their own fixtures: it is a persisted wire value, and a case that read it
from the module could not catch a change to it.")

(defun store-ctx ()
  "A fresh context with a session store mounted."
  (let ((ctx (make-context)))
    (context-plugin ctx 'session-store)
    ctx))

(defun with-projections (ctx)
  "CTX with a projection registry mounted as well."
  (context-plugin ctx 'session-projection-registry)
  ctx)

(defun full-ctx ()
  "A fresh context with both plugins mounted."
  (with-projections (store-ctx)))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (context-get ctx +sessions-service-name+))

(defun projections-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun create-session (ctx id &optional options)
  "Create a session through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id options))

(defun register-inbox (ctx)
  "Register the standard inbox projection on CTX's registry, answering its disposer."
  (session-projection-registry-register (projections-of ctx) ctx
                                        +inbox-projection-definition+))

;;; ---------------------------------------------------------------------------
;;; Messages and agents
;;; ---------------------------------------------------------------------------

(defun user-text (text &key plugin)
  "One user message holding TEXT, attributed to PLUGIN or to the user."
  (create-user-message (vector (list :type :text :text text))
                       (if plugin
                           (list :kind :plugin :plugin plugin)
                           (list :kind :user))))

(defclass stub-agent (agent)
  ((inbox :initform nil)
   (ctx :initform nil))
  (:documentation
   "A live agent with the members the dispatcher's carrier reads, and defaults.

The original's `stubAgent' object literal; a class is what an interface is here."))

(defun stub-agent (id &optional session)
  "One live agent named ID over SESSION, or over a fresh session named ID."
  (make-instance 'stub-agent :id id :session (or session (session-create id))))

(defun inbox-agent (&optional (id "inbox"))
  "A context, a session, a stub agent, and the inbox over them.

Answers a plist holding `:CTX', `:SESSION', `:AGENT', and `:INBOX'."
  (let* ((ctx (full-ctx))
         (session (create-session ctx id))
         (agent (stub-agent id session)))
    (register-inbox ctx)
    (list :ctx ctx :session session :agent agent
          :inbox (make-react-loop-inbox (projections-of ctx) session
                                        (agent-events ctx agent)))))

(defun reconstruct-persisted-inbox (id populate)
  "Populate a session before any registry exists, then reconstruct and answer the failure.

POPULATE receives the session and appends the splice history.  The registry is
mounted only after it runs, so the reconstruction — not the append — is what reads
the log, which is the case's whole point."
  (let* ((ctx (store-ctx))
         (session (create-session ctx id)))
    (funcall populate session)
    (with-projections ctx)
    (let* ((agent (stub-agent id session))
           (inbox (make-react-loop-inbox (projections-of ctx) session
                                         (agent-events ctx agent))))
      (register-inbox ctx)
      (let ((condition (signalled-condition (lambda () (inbox-next-turn inbox)))))
        (unless condition
          (error "persisted inbox reconstruction unexpectedly succeeded"))
        condition))))

(defun watch (ctx name key)
  "Answer a thunk answering KEY of every NAME payload dispatched through CTX.

The collected values are read through the closure rather than returned from here:
a Common Lisp list is a value, so handing it out at subscription time would hand
out the empty list the listener is about to push onto."
  (let ((collected '()))
    (context-on ctx name (lambda (payload) (push (getf payload key) collected)))
    (lambda () (reverse collected))))

;;; ---------------------------------------------------------------------------
;;; The tool-call scheduler
;;; ---------------------------------------------------------------------------
;;; The scheduler sits between the registry and the driver: it reads each call's
;;; live concurrency mode from the registry and drives the registry's four staged
;;; calls.  These fixtures mount the services it reaches and run it under a fresh
;;; initiator boundary, which is the boundary a turn normally establishes.

(defun loop-ctx ()
  "A context with the session store, the prompt registry, the tool registry, and
the agent registry — everything the scheduler reaches, and nothing more."
  (let ((ctx (make-context)))
    (context-plugin ctx 'session-store)
    (context-plugin ctx 'dsh.core.system-prompt:system-prompt '())
    (context-plugin ctx 'tool-runtime '())
    (context-plugin ctx 'agent-registry)
    ctx))

(defun tools-of (ctx)
  "The tool registry mounted on CTX."
  (context-get ctx +tool-runtime-service-name+))

(defun make-journal ()
  "A mutable record several fixtures append their visits to.

A cons rather than a list: Common Lisp passes values, so a tool that captured a
plain list would push onto ITS OWN binding and the caller would see nothing.  The
cons is shared by everything the caller hands it to."
  (list '()))

(defun journal-add (journal entry)
  "Record ENTRY in JOURNAL."
  (push entry (car journal))
  nil)

(defun journal-entries (journal)
  "JOURNAL's entries, oldest first."
  (reverse (car journal)))

(defun note-tool (name &key journal parallel abort)
  "A tool recording its visit to JOURNAL and answering one text block.

PARALLEL makes it a parallel-safe sibling; ABORT, when supplied, is aborted from
inside the body, which is how a case interrupts a group mid-flight."
  (define-content-tool-fixture
    (append (list :name name
                  :description (format nil "note ~a" name)
                  :parameters (list "id" (list "type" "string" "required" t))
                  :execute (lambda (args exec)
                             (declare (ignore exec))
                             (let ((id (field args "id")))
                               (journal-add journal (format nil "~a-start-~a" name id))
                               (when abort (dsh.util.timeout:abort-signal-abort abort "user cancel"))
                               (journal-add journal (format nil "~a-end-~a" name id))
                               (vector (list :type :text
                                             :text (format nil "~a-~a" name id))))))
            (when parallel
              (list :is-concurrency-safe (lambda (args)
                                           (declare (ignore args))
                                           t))))))

(defun call-block (id name args)
  "One assistant tool-call block over ARGS, a plist of argument name to value.

The arguments are the raw JSON text a model emits, which is what the scheduler
parses back into the tool's own value."
  (list :type :tool-call :id id :name name
        :arguments (dsh.util.json:json-stringify args)))

(defun run-scheduled (ctx session blocks &key signal (accept-context nil accept-supplied-p))
  "Run BLOCKS through the scheduler under a fresh initiator boundary.

Answers `(VALUES RESULT CONTEXTS)': the scheduler's own answer, and a thunk
answering the result contexts the group accepted, oldest first."
  (let* ((agents (context-get ctx +agents-service-name+))
         (agent (stub-agent "scheduler" session))
         (collected '())
         (acceptor (if accept-supplied-p
                       accept-context
                       (lambda (message) (push message collected)))))
    (values (agent-registry-with-initiator
             agents agent
             (lambda ()
               (execute-tool-calls ctx 1 1 blocks
                                   (or signal (make-abort-signal))
                                   acceptor)))
            (lambda () (reverse collected)))))

;;; ---------------------------------------------------------------------------
;;; Reading one session's tool rows
;;; ---------------------------------------------------------------------------

(defun event-call-ids (session type)
  "The call ids SESSION's events of TYPE carry, oldest first."
  (let ((ids '()))
    (loop for event across (session-events session)
          when (eq (event-type event) type)
            do (push (if (eq type :tool/call)
                         (getf (event-data event) :call-id)
                         (getf (message-source (getf (event-data event) :message)) :call-id))
                     ids))
    (nreverse ids)))

(defun session-result (session call-id)
  "The `tool/result' event for CALL-ID, or NIL."
  (loop for event across (session-events session)
        when (and (eq (event-type event) :tool/result)
                  (equal call-id (getf (message-source (getf (event-data event) :message))
                                       :call-id)))
          return event))

(defun result-content (session call-id)
  "CALL-ID's result message content, as a list."
  (let ((event (session-result session call-id)))
    (and event
         (coerce (getf (aref (message-content (getf (event-data event) :message)) 0) :content)
                 'list))))

(defun result-text (session call-id)
  "The first text CALL-ID's result carries, or NIL."
  (let ((content (result-content session call-id)))
    (and content (content-block-text (first content)))))

(defun result-error-p (session call-id)
  "Whether CALL-ID's result records a failure."
  (let ((event (session-result session call-id)))
    (and event (getf (aref (message-content (getf (event-data event) :message)) 0) :error-p))))

(defun result-error (session call-id)
  "CALL-ID's structured failure identity, or NIL for a success."
  (let ((event (session-result session call-id)))
    (and event (getf (event-data event) :error))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'agent-loop-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-loop Common Lisp port~%" passed)
    (unless passed
      (error "The harness agent-loop test suite failed."))
    passed))