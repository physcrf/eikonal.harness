;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A session store, a projection registry, and the inbox facade the upstream
;;;; cases build their subjects out of.  The registry is mounted separately from
;;;; the store on purpose: one case populates a session BEFORE the registry exists,
;;;; so the reconstruction is what reads the log.

(in-package #:eikonal.harness.native.agent-loop/tests)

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
;;; Plists
;;; ---------------------------------------------------------------------------

(defun plist-merge (plist &rest pairs)
  "PLIST with PAIRS merged in, keeping each key's position when it states one.

The original's object spread `{...config, key: value}'.  GETF reads the first
occurrence of a key, so appending without replacing would silently keep the base
value and the case's own override would never be seen."
  (let ((result plist))
    (loop for (key value) on pairs by #'cddr
          do (setf result (%plist-merge-one result key value)))
    result))

(defun %plist-merge-one (plist key value)
  "PLIST with KEY bound to VALUE, in KEY's existing position when it has one."
  (if (loop for (existing) on plist by #'cddr thereis (eq existing key))
      (let ((result (copy-list plist)))
        (setf (getf result key) value)
        result)
      (append plist (list key value))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defparameter +owned-source+ "runtime-context"
  "The producer kind the dynamic runtime-context snapshot is attributed to.

Spelled literally here rather than read from the module, as the upstream suites
spell their own fixtures: it is a persisted wire value, and a case that read it
from the module could not catch a change to it.")

(defun store-ctx ()
  "A fresh context with a session store mounted."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    ctx))

(defun with-projections (ctx)
  "CTX with a projection registry mounted as well."
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
  ctx)

(defun full-ctx ()
  "A fresh context with both plugins mounted."
  (with-projections (store-ctx)))

;;; ---------------------------------------------------------------------------
;;; Mounting the loop
;;; ---------------------------------------------------------------------------
;; The source fixture loaded the loop as a cordis plugin and read its service from
;; the context.  The native loop is a plain service the native host mounts and
;; provides under the same consumer-visible key; every deployment it needs is
;; resolved here, in the fixture, and handed over as a constructor argument.

(defun optional-host-service (ctx name)
  "CTX's service NAME, or NIL when the tree provides none."
  (host:host-service ctx name))

(defun make-native-agent-loop (ctx &key configuration)
  "Construct the native loop over CTX's deployments, without mounting it."
  (make-agent-loop-service
   :context ctx
   :configuration (make-agent-loop-settings (or configuration '()))
   :agents (host:host-service ctx +agents-service-name+)
   :sessions (host:host-service ctx +sessions-service-name+)
   :tool-runtime (host:host-service ctx +tool-runtime-service-name+)
   :system-prompt (host:host-service
                   ctx +system-prompt-service-name+)
   :projections (host:host-service
                 ctx +session-projections-service-name+)
   :settings (optional-host-service ctx 'eikonal.harness.native.settings:settings)
   :persistence (optional-host-service ctx +session-persistence-service-name+)))

(defun mount-native-agent-loop (ctx &key configuration (await t) (provide t))
  "Mount the native loop over CTX and answer the adapter's plugin fiber.

The service's own name (`:AGENT-LOOP-SERVICE') is mapped onto
+AGENT-LOOP-SERVICE-NAME+, the key a consumer resolves and the one the tree's row
provides.  AWAIT re-signals a failed load, which is what the source's PLUG did;
PROVIDE NIL mounts the service without publishing it."
  (let* ((service (make-native-agent-loop ctx :configuration configuration))
         (name (eikonal.harness.native.service:service-name service))
         (fiber
           (host:context-mount-bundle ctx (list service) :provide (when provide
                             (list (cons name +agent-loop-service-name+))))))
    (when (and await (eq :failed (host:fiber-state fiber)))
      (host:fiber-await fiber))
    fiber))

(defun loop-service (ctx)
  "CTX's native loop service, read by the key a consumer would use."
  (host:host-service ctx +agent-loop-service-name+))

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
  "Register the standard inbox projection on CTX's registry, answering its handle."
  (session-projection-registry-register (projections-of ctx) ctx
                                        +inbox-projection-definition+))

;;; ---------------------------------------------------------------------------
;;; Messages and agents
;;; ---------------------------------------------------------------------------

(defun user-text (text &key plugin kind)
  "One user message holding TEXT, attributed to PLUGIN, KIND, or the user.

KIND is a producer kind a projection owns (the runtime-context snapshot); PLUGIN
is the released wrapper spelling the migrations lift."
  (encode-message
   (create-user-message (vector (list :type :text :text text))
                        (cond (kind (list :kind kind))
                              (plugin (list :kind :plugin :plugin plugin))
                              (t (list :kind :user))))))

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
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx :configuration '())
    ;; The scheduler runs calls through the executor the composition selects; the
    ;; fixture mounts the native one, as a shipped composition does.
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    ctx))

(defun tools-of (ctx)
  "The tool registry CTX reaches, falling back to the root it was minted under."
  (host:host-service ctx +tool-runtime-service-name+))

(defun make-journal ()
  "A mutable record several fixtures append their visits to.

A cons holding the entries newest first, plus the mutex that makes it safe now
that a body can run on a pool worker: two workers pushing onto one list
concurrently lose an entry, and a case that counts visits would then read a
scheduling accident as a scheduling rule.  The cons is shared by everything the
caller hands it to, because Common Lisp passes values."
  (list '() (sb-thread:make-mutex :name "dsh test journal")))

(defun journal-add (journal entry)
  "Record ENTRY in JOURNAL."
  (sb-thread:with-mutex ((second journal))
    (push entry (car journal)))
  nil)

(defun journal-entries (journal)
  "JOURNAL's entries, oldest first."
  (reverse (car journal)))

(defstruct (meeting (:constructor make-meeting (expected &key (timeout 0.3)))
                    (:conc-name meeting-))
  "A rendezvous tool bodies must reach before any of them returns.

EXPECTED is how many bodies a meeting takes, TIMEOUT how long a body waits for the
others before giving up.  The answer is what makes one fixture cover both
schedulings: bodies that meet a full set report `joined', and a body that gives up
reports `alone', which is what a cap with no room for it forces.  A completed
meeting clears the count, so bodies arriving afterwards form the next meeting
rather than being released by the previous one."
  (expected 1)
  (timeout 0.3)
  (arrived 0)
  (generation 0)
  (lock (sb-thread:make-mutex :name "dsh test meeting")))

(defun meeting-meet (meeting)
  "Wait at MEETING, answering `\"joined\"' when a full set met and `\"alone\"' on timeout.

A body that gives up leaves the count, so it cannot be the partner that releases a
later arrival.  The wait is a poll rather than a condition variable: this SBCL's
`CONDITION-WAIT' gives the mutex up for the extent of a `:timeout' and does not
take it back when the timeout expires, so a body that timed out would be waiting
again with the lock no longer held.  Polling leaves the lock's ownership exactly
where this reads it, and the deadline — not a wakeup — is what ends the wait."
  (let* ((lock (meeting-lock meeting))
         (deadline (+ (get-internal-real-time)
                      (round (* (meeting-timeout meeting)
                                internal-time-units-per-second))))
         (arrival (sb-thread:with-mutex (lock)
                    (incf (meeting-arrived meeting))
                    (if (>= (meeting-arrived meeting) (meeting-expected meeting))
                        (progn
                          (setf (meeting-arrived meeting) 0)
                          (incf (meeting-generation meeting))
                          :met)
                        (meeting-generation meeting)))))
    (if (eq arrival :met)
        "joined"
        (let ((answer nil))
          (loop until answer
                do (sleep 0.005)
                   (setf answer
                         (sb-thread:with-mutex (lock)
                           (cond
                             ((/= arrival (meeting-generation meeting)) "joined")
                             ((> (get-internal-real-time) deadline)
                              (decf (meeting-arrived meeting))
                              "alone")))))
          answer))))

(defun note-tool (name &key journal parallel meeting observe)
  "A tool recording its visit to JOURNAL and answering one text block.

PARALLEL makes it a parallel-safe sibling.  MEETING, when supplied, is a rendezvous
the body waits at between its two journal entries, and the second entry says
whether the wait found a full set of partners — the only way a case can tell
overlap from serialization without depending on how a worker was scheduled.
OBSERVE, when supplied, is called on whichever thread runs the body and its answer
is journaled between the two entries, which is how a case reads a dynamic binding
the body sees."
  (define-content-tool-fixture
    (list* :name name
           :description (format nil "note ~a" name)
           :parameters (list "id" (list "type" "string" "required" t))
           :execute (lambda (args exec)
                      (declare (ignore exec))
                      (let ((id (field args "id")))
                        (journal-add journal (format nil "~a-start-~a" name id))
                        (when observe
                          (journal-add journal (format nil "~a-saw-~a-~a"
                                                       name id (funcall observe))))
                        (journal-add journal
                                     (format nil "~a-end-~a~@[-~a~]" name id
                                             (and meeting (meeting-meet meeting))))
                        (vector (list :type :text
                                      :text (format nil "~a-~a" name id)))))
           (when parallel
             (list :is-concurrency-safe (lambda (args)
                                          (declare (ignore args))
                                          t))))))

(defun call-block (id name args)
  "One assistant tool-call block over ARGS, a plist of argument name to value.

The arguments are the raw JSON text a model emits, which is what the scheduler
parses back into the tool's own value."
  (list :type :tool-call :id id :name name
        :arguments (eikonal.harness.util.json:json-stringify args)))

(defun run-scheduled (ctx session blocks &key signal cap
                                                  (accept-context nil accept-supplied-p))
  "Run BLOCKS through the scheduler under a fresh initiator boundary.

CAP, when supplied, is the parallelism a pool is built with and handed to the
scheduler: `:CAP 2' lets two bodies overlap, `:CAP 1' is a pool whose cap is one.
The default is no pool at all, which is the one-lane shape the scheduler had
before pools existed.

Answers `(VALUES RESULT CONTEXTS)': the scheduler's own answer, and a thunk
answering the result contexts the group accepted, oldest first."
  (let* ((agents (context-get ctx +agents-service-name+))
         (agent (stub-agent "scheduler" session))
         (collected '())
         (pool (when cap (make-dispatch-pool :limit (lambda () cap))))
         (acceptor (if accept-supplied-p
                       accept-context
                       (lambda (message) (push message collected)))))
    (unwind-protect
         (values (agent-registry-with-initiator
                  agents agent
                  (lambda ()
                    (execute-tool-calls ctx 1 1 blocks
                                        (or signal (make-abort-signal))
                                        acceptor
                                        pool nil
                                        :tool-runtime (tools-of ctx)
                                        :agents agents)))
                 (lambda () (reverse collected)))
      (when pool (dispatch-pool-dispose pool)))))

;;; ---------------------------------------------------------------------------
;;; Reading one session's tool rows
;;; ---------------------------------------------------------------------------

(defun event-call-ids (session type)
  "The call ids SESSION's events of TYPE carry, oldest first."
  (let ((ids '()))
    (loop for event across (session-events session 0 nil :decode nil)
          when (eq (event-type event) type)
            do (push (if (eq type :tool/call)
                         (getf (event-data event) :call-id)
                         (getf (message-source (getf (event-data event) :message)) :call-id))
                     ids))
    (nreverse ids)))

(defun session-result (session call-id)
  "The `tool/result' event for CALL-ID, or NIL."
  (loop for event across (session-events session 0 nil :decode nil)
        when (and (eq (event-type event) :tool/result)
                  (equal call-id (getf (message-source (getf (event-data event) :message))
                                       :call-id)))
          return event))

(defun result-message (session call-id)
  "The message CALL-ID's result event carries, or NIL."
  (let ((event (session-result session call-id)))
    (and event (getf (event-data event) :message))))

(defun result-content (session call-id)
  "CALL-ID's result blocks, as a list.

A native-v4 answer keeps them on the message; the released-v3 wrapper kept them
inside one `tool-result` block."
  (let ((message (result-message session call-id)))
    (and message
         (if (eq (getf message :role) :tool)
             (coerce (message-content message) 'list)
             (coerce (getf (aref (message-content message) 0) :content) 'list)))))

(defun result-text (session call-id)
  "The first text CALL-ID's result carries, or NIL."
  (let ((content (result-content session call-id)))
    (and content (content-block-text (first content)))))

(defun result-error-p (session call-id)
  "Whether CALL-ID's result records a failure."
  (let ((message (result-message session call-id)))
    (and message
         (if (eq (getf message :role) :tool)
             (eq (getf message :is-error) t)
             (getf (aref (message-content message) 0) :is-error)))))

(defun result-error (session call-id)
  "CALL-ID's structured failure identity, or NIL for a success."
  (let ((event (session-result session call-id)))
    (and event (getf (event-data event) :error))))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------
;; The driver cannot be tested without a model.  These fixtures are the original's
;; `mock-adapter.ts': a written-down script of chunks, one entry consumed per call,
;; and every call remembered for the case to inspect.

(defun text-response (text)
  "One scripted reply streaming TEXT, then finishing on its own."
  (let ((chunks (list (list :type :block-start :index 0 :block-type :text))))
    (loop for character across text
          do (setf chunks (append chunks
                                  (list (list :type :text-delta :index 0
                                              :text (string character))))))
    (coerce (append chunks
                    (list (list :type :block-end :index 0
                                :block (list :type :text :text text))
                          (list :type :usage :usage (list :input-tokens 10
                                                          :output-tokens (length text)))
                          (list :type :finish :reason (list :kind :stop))))
            'vector)))

(defclass mock-adapter (llm-adapter)
  ((script :initarg :script :accessor mock-adapter-script)
   (requests :initform '() :accessor mock-adapter-requests))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served.

Each call shifts the next entry, so the nth model call gets the nth reply and an
exhausted script refuses the call, exactly as the original's does.  An entry is a
vector of chunks or a function of the request answering one.

The original also scripts `'hang'` and `'hang-slow'` entries that stream a prefix
and then wait to be aborted.  Waiting is what a synchronous port cannot express, so
the case that needs one delivers its cancellation from inside a scripted function
instead; see `tests/agent.lisp'."))

(defmethod adapter-stream ((adapter mock-adapter) options &key on-chunk)
  (push options (mock-adapter-requests adapter))
  (let ((entry (pop (mock-adapter-script adapter))))
    (unless entry
      (error "MockAdapter: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

(defun failed-response (message code)
  "One scripted reply that fails the call with CODE.

The original's `fail' helper throws an `LlmError' from the async generator, which
its runtime normalizes into a terminal error finish.  Here the scripted entry is a
function of the request that signals, and this port's runtime normalizes an adapter
failure into the same terminal error finish, so the failure reaches the driver at
the same place and the case observes it through the same event."
  (lambda (options)
    (declare (ignore options))
    (error (make-llm-error message code))))

(defun tool-call-response (call-id name args &optional text)
  "One scripted reply calling NAME with ARGS, optionally after streaming TEXT.

The original's `toolCallResponse': the arguments arrive as two deltas, which is
what makes the assembler accumulate them rather than take a `block-end' at face
value, and the finish reason is `tool-calls' rather than `stop'."
  (let* ((arguments (eikonal.harness.util.json:json-stringify args))
         (index (if text 1 0))
         (split (min 5 (length arguments)))
         (call (list (list :type :block-start :index index :block-type :tool-call)
                     (list :type :tool-call-delta :index index
                           :id call-id :name name
                           :arguments-delta (subseq arguments 0 split))
                     (list :type :tool-call-delta :index index :id call-id
                           :arguments-delta (subseq arguments split))
                     (list :type :block-end :index index
                           :block (list :type :tool-call :id call-id :name name
                                        :arguments arguments))
                     (list :type :usage :usage (list :input-tokens 10 :output-tokens 5))
                     (list :type :finish :reason (list :kind :tool-calls)))))
    (coerce (append (when text
                      (list (list :type :block-start :index 0 :block-type :text)
                            (list :type :text-delta :index 0 :text text)
                            (list :type :block-end :index 0
                                  :block (list :type :text :text text))))
                    call)
            'vector)))

(defclass route-mock-adapter (mock-adapter)
  ((reasoning :initarg :reasoning :initform nil :reader route-adapter-reasoning)
   (default-max-tokens :initarg :default-max-tokens :initform nil
                       :reader route-adapter-default-max-tokens)
   (context-window :initarg :context-window :initform nil
                   :reader route-adapter-context-window)
   (system-prompt-update :initarg :system-prompt-update :initform nil
                         :accessor route-adapter-system-prompt-update))
  (:documentation
   "The original's MockAdapter: a script plus the route metadata it declares.

`reasoning', `defaultMaxTokens', and `systemPromptUpdate' are the three constructor
arguments the original takes beside the script; `CONTEXT-WINDOW' is the fourth
thing its cases declare, by overriding `resolveModel' in an anonymous subclass —
one slot here rather than a class per case.  At most one of these is set by any
case, exactly as upstream sets at most one per adapter."))

(defmethod adapter-resolve-model ((adapter route-mock-adapter) provider model
                                 &optional signal)
  "PROVIDER/MODEL's metadata, plus whatever this adapter declares about the route."
  (declare (ignore signal))
  (let ((info (list :provider provider :id model :name model)))
    (when (route-adapter-reasoning adapter)
      (setf info (append info (list :reasoning (route-adapter-reasoning adapter)))))
    (when (route-adapter-default-max-tokens adapter)
      (setf info (append info (list :default-max-tokens
                                    (route-adapter-default-max-tokens adapter)))))
    (when (route-adapter-context-window adapter)
      (setf info (append info (list :context (list :context-window
                                                   (route-adapter-context-window adapter))))))
    (when (route-adapter-system-prompt-update adapter)
      (setf info (append info (list :system-prompt-update
                                    (route-adapter-system-prompt-update adapter)))))
    info))

(defun efforts (default &rest rows)
  "A reasoning declaration offering ROWS, of which DEFAULT is the provider default.

ROWS are `(id name)' pairs, which is the original's effort record: the id is what a
request asks for and the name is what a surface prints."
  (list :efforts (coerce (loop for (id name) in rows
                               collect (list :id id :name name))
                         'vector)
        :default-effort default))

(defun route-adapter (script &key reasoning default-max-tokens context-window
                                 system-prompt-update)
  "One scripted adapter declaring the route metadata a case needs."
  (make-instance 'route-mock-adapter
                 :script script
                 :reasoning reasoning
                 :default-max-tokens default-max-tokens
                 :context-window context-window
                 :system-prompt-update system-prompt-update))

;;; ---------------------------------------------------------------------------
;;; The driver
;;; ---------------------------------------------------------------------------
;; The upstream cases mount the loop as a plugin and build their agent through its
;; factory.  The factory is `index.ts', the next batch, so these cases mount what
;; the factory would mount and build the agent directly; the batch's boundary note
;; records the difference.

(defun driver-ctx ()
  "A context with everything one driver reaches, reached the way a driver reaches it.

Upstream hosts the loop as a plugin whose dependencies are the six deployments it
is built on (`['agents', 'sessions', 'llm', 'tools', 'systemPrompt',
'sessionProjections']'), and its cases build their subject from that plugin's own
context, so a service a sibling plugin provided is visible both to the loop and
to everything the loop mints beneath itself.  The plugin itself is the next
batch, so this fixture declares the same six dependencies through CONTEXT-INJECT
and answers the context the loop was given.

Reading them from the root would also resolve, but it would not be the context a
driver runs in: the agent scope is minted under this one, and a scope's reads
walk from its own fiber up through the loop's, which is where an injected
dependency lives."
  (let ((ctx (loop-ctx)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (register-inbox ctx)
    (let ((driver-ctx
            (host:fiber-ctx
             (context-inject ctx (list +agents-service-name+
                                       +sessions-service-name+
                                       ;; The LLM runtime's service is named
                                       ;; `llm', and the symbol is the provider's
                                       ;; own: an inject entry is matched by name
                                       ;; identity.
                                       'eikonal.harness.native.llm:llm
                                       +session-projections-service-name+
                                       +system-prompt-service-name+
                                       +tool-runtime-service-name+)
                             (lambda (ctx config)
                               (declare (ignore config))
                               ctx)))))
      ;; The native loop is mounted over the same assignments; the driver cases
      ;; read its four constructor dependencies rather than a tree lookup.
      (mount-native-agent-loop driver-ctx :configuration (list :agents #()))
      driver-ctx)))

(defun driver-over (ctx id session)
  "One driver over SESSION, wired with the loop service CTX mounted.

The loop service's four registry dependencies are handed to the driver as
constructor arguments, exactly as the factory does."
  (let ((service (loop-service ctx)))
    (make-react-loop-agent
     ctx id (list :provider "mock" :model "mock") session
     :agents (agent-loop-service-agents service)
     :projections (agent-loop-service-projections service)
     :tool-runtime (agent-loop-service-tool-runtime service)
     :system-prompt (agent-loop-service-system-prompt service))))

(defun driver-agent (ctx id adapter)
  "One driver over a fresh session named ID, with ADAPTER serving the mock route."
  (llm-register-adapter ctx (list "mock") adapter)
  (driver-over ctx id (create-session ctx id)))

(defun event-types (session)
  "SESSION's committed event types, oldest first."
  (map 'list #'event-type (session-events session 0 nil :decode nil)))

(defun unchecked-user-message (content)
  "One user message carrying CONTENT with no check of its own.

The original's case builds its message through `createUserMessage' over a BigInt,
which `structuredClone' accepts and only the durable append refuses.  This port's
constructor refuses such a value there and then, so the case spells the message
out to reach the append's own refusal."
  (list :id "unchecked" :role :user :content content
        :source (list :kind :plugin :plugin "p")))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current case's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (host:message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into the observation list.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current case's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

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

(test turn-options-are-keyed-by-the-waking-message
  ;; RF1.7 ①：预算/策略跟着消息走，而不是跟着调用者的动态绑定。
  (let ((agent (make-instance 'eikonal.harness.native.agent-loop::react-loop-agent
                              :loop-ctx nil :phase nil
                              :request-surface-generation 0
                              :dispatch nil :scope nil)))
    (let ((message (list :kind :user)))
      (is (null (eikonal.harness.native.agent-loop:agent-turn-options agent message)))
      (eikonal.harness.native.agent-loop:agent-register-turn-options
       agent message '(:max-steps 1 :max-wall-ms 5))
      (is (equal '(:max-steps 1 :max-wall-ms 5)
                 (eikonal.harness.native.agent-loop:agent-turn-options agent message)))
      (eikonal.harness.native.agent-loop:agent-clear-turn-options agent message)
      (is (null (eikonal.harness.native.agent-loop:agent-turn-options agent message))))))
