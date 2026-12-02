;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; One fixture carries this file: `HARNESS' mounts the composition every case
;;;; drives — the session store, the projection registry, the prompt registry, the
;;;; agent registry, the tool registry, the goal service, and the turn-boundary
;;;; projection — then plugs the goal tools and registers one live root agent over
;;;; a store-published session.  A helper opens and closes model turns on that
;;;; session, because a goal tool's authority cut is the open turn's event range,
;;;; and another executes one registered tool under an optional driver initiator.

(in-package #:eikonal.harness.native.tool-goal/tests)

(def-suite tool-goal-suite
  :description "The model-facing goal tools: registration, execution authority, and state transitions.")

(in-suite tool-goal-suite)
(defun mount-native-executor (ctx)
  "Select native execution through the native service, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (cordis:context-get
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
         :provide nil)))


;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun %entry-tail (plist key)
  "The cons whose car is KEY in PLIST, or NIL when PLIST states none.

`member' cannot answer this: it searches every ELEMENT, so a value that happens to
equal a key would be found first.  Stepping by CDDR visits keys only."
  (loop for cell on plist by #'cddr
        when (equal key (car cell)) return cell))

(defun matches (actual expected)
  "Whether ACTUAL holds every entry EXPECTED states, recursively.

The original's `toMatchObject': an object matches when each of its own entries
matches, so a goal carrying a freshly minted id still matches a notice that states
only the fields under test."
  (cond ((and (vectorp expected) (vectorp actual))
         (and (= (length actual) (length expected))
              (loop for index from 0 below (length expected)
                    always (matches (aref actual index) (aref expected index)))))
        ((and (consp expected) (consp actual))
         (loop for (key value) on expected by #'cddr
               for tail = (%entry-tail actual key)
               always (and tail (matches (second tail) value))))
        (t (deep-equal-json actual expected))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun error-code (result)
  "The stable code a failed tool RESULT carries, or NIL when it succeeded."
  (getf (getf (getf result :error) :info) :code))

(defun field (object name)
  "NAME's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; The tool registry's definitions
;;; ---------------------------------------------------------------------------

(defun tool-of (ctx name)
  "The definition NAME resolves to in CTX's registry, or NIL."
  (tool-runtime-get (tools-of ctx) name))

(defun tool-name (definition)
  "DEFINITION's registered name."
  (json-object-field definition "name"))

(defun tool-present-call (definition)
  "DEFINITION's pending-state presenter, or NIL."
  (json-object-field definition "present-call"))

(defun section-of (ctx name)
  "The prompt section NAME in CTX's assembled prompt, or NIL."
  (find name (getf (system-prompt-assemble (prompts-of ctx) ctx) :sections)
        :key (lambda (section) (getf section :name)) :test #'equal))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))


(defun mount-tool-goal (ctx config)
  "Mount the native goal tools with CONFIG, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-goal:make-goal-tool-service
                :context ctx
                :services (list :agents (context-get ctx +agents-service-name+)
                                :goal (context-get ctx +goal-service-name+)
                                :projections (context-get ctx +session-projections-service-name+)
                                :prompts (context-get ctx +system-prompt-service-name+)
                                :tools (context-get ctx +tool-runtime-service-name+))
                :configuration config))
         :provide nil)))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (context-get ctx +sessions-service-name+))

(defun registry-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun agents-of (ctx)
  "The agent registry mounted on CTX."
  (context-get ctx +agents-service-name+))

(defun tools-of (ctx)
  "The tool registry mounted on CTX."
  (context-get ctx +tool-runtime-service-name+))

(defun prompts-of (ctx)
  "The prompt registry mounted on CTX."
  (context-get ctx +system-prompt-service-name+))

(defun goals-of (ctx)
  "The goal service CTX provides."
  (context-get ctx +goal-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and stub agents
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defvar *call-counter* 0
  "Makes every tool call id this run mints distinct.")

(defvar *tool-signal* (make-abort-signal)
  "The one cancellation signal every test call shares.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defun mint-call ()
  "A fresh tool call id."
  (format nil "call-~d" (incf *call-counter*)))

(defclass inbox-agent (agent)
  ()
  (:documentation
   "A live agent whose injection enters its own Inbox's next-step list.

The original's stub object literal defines `inject' to append to its test inbox;
this is the class method that carries the same behavior."))

(defmethod agent-inject ((subject inbox-agent) message)
  "Append MESSAGE to the pending next-step list."
  (inbox-append (agent-inbox subject) :next-step message))

(defstruct (stub (:constructor %make-stub (agent)))
  "One test agent handle: the live agent its cases drive."
  (agent nil :read-only t))

(defun stub-session (stub)
  "STUB's session."
  (agent-session (stub-agent stub)))

(defun stub-inbox (stub)
  "STUB's inbox."
  (agent-inbox (stub-agent stub)))

(defun spawn-stub (ctx id &optional session)
  "Build one live, running agent handle over SESSION, or a fresh detached session.

A session is supplied for the harness root, which must be store-published for the
goal service to observe it; the other stubs' sessions are detached because no
case persists through them."
  (let* ((session (or session (session-create id)))
         (agent (make-instance 'inbox-agent
                               :id (session-id session)
                               :session session
                               :inbox (create-inbox-stub)
                               :status :running
                               :ctx ctx)))
    (%make-stub agent)))

(defun harness (&key config)
  "Mount the composition, plug the goal tools, and answer a (:CTX :FIBER :ROOT) list.

CONFIG is the tool-goal deployment configuration; omitted means the schema's own
default is materialized by the plugin."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (plug ctx 'agent-registry)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (session-projection-registry-register (registry-of ctx) ctx
                                          +turn-boundary-projection-definition+)
    (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx)
    (let* ((fiber (mount-tool-goal ctx config))
           (root (spawn-stub ctx (mint "goal-tool-root")
                             (session-store-create (store-of ctx) ctx
                                                   (mint "goal-tool-root")))))
      (agent-registry-register (agents-of ctx) ctx (stub-agent root))
      (list :ctx ctx :fiber fiber :root root))))

(defun config-ctx ()
  "Mount the four services the direct-configuration cases register against."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (plug ctx 'agent-registry)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx)
    ctx))

;;; ---------------------------------------------------------------------------
;;; Turns and execution
;;; ---------------------------------------------------------------------------

(defun open-turn (stub source &optional (text "prompt"))
  "Open one message-triggered turn with its accepted model-visible input.

Answers the turn number.  The queued message is claimed through the stub inbox,
which is what the driver's own claim would do, and then written to the session as
a balanced `turn/start' plus its admitted messages."
  (let* ((session (stub-session stub))
         (turn (1+ (loop for event across (session-events session 0 nil :decode nil)
                         when (eq (event-type event) :turn/start)
                           maximize (getf (event-data event) :turn) into highest
                         finally (return (or highest 0)))))
         (message (create-user-message (vector (list :type :text :text text))
                                       source)))
    (inbox-append (stub-inbox stub) :next-turn message)
    (let ((claimed (inbox-splice (stub-inbox stub) :next-turn 0 1 (vector))))
      (when (zerop (length claimed))
        (error "expected queued turn input"))
      (session-append session :turn/start (list :turn turn))
      (loop for admitted across claimed
            do (session-append session :user/message admitted :surface-op :append))
      turn)))

(defun close-turn (stub turn)
  "Close the currently open test TURN."
  (session-append (stub-session stub) :turn/end
                  (list :turn turn :reason (list :kind :completed))))

(defun execute (ctx name args &optional agent (initiator agent))
  "Execute one registered tool under AGENT as the optional driver initiator.

With no AGENT there is no initiator either, which is the agentless call the
authority checks refuse."
  (let ((run (lambda ()
               (tool-runtime-execute
                (tools-of ctx)
                (append (list :signal *tool-signal*
                              :call-id (mint-call)
                              :name name
                              :arguments args)
                        (when agent (list :agent agent)))))))
    (if initiator
        (agent-registry-with-initiator (agents-of ctx) initiator run)
        (funcall run))))

;;; ---------------------------------------------------------------------------
;;; Reading a tool result
;;; ---------------------------------------------------------------------------

(defun result-json (result)
  "The compact JSON value a successful goal tool returned, as a parsed record.

Also checks the two things the original's helper does: the call succeeded, and
the rendered text block is exactly that value."
  (is (not (getf result :is-error)))
  (let ((block (aref (getf result :content) 0)))
    (is (eq (getf block :type) :text))
    (is (equal (getf block :text) (json-stringify (getf result :value))))
    (getf result :value)))

(defun result-goal (result)
  "The `goal' sub-object a successful goal tool returned."
  (let ((goal (json-object-field (result-json result) "goal")))
    (is (consp goal))
    goal))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-goal-suite "Harness tool-goal Common Lisp port")
