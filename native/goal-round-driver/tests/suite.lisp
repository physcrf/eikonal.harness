;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; One fixture carries this file.  HARNESS mounts the composition every case
;;;; drives — the loop's prerequisite services, the goal service, the native
;;;; goal-round driver, the production loop, and one scripted adapter — then
;;;; creates one live agent over a store-published session, which is what the
;;;; original's `harness' does.  The scripted adapter is the original's
;;;; `ScriptedAdapter': a written-down list of chunk vectors, one entry consumed
;;;; per model call, and every call remembered for the case to inspect.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no `await', so most `waitFor' helpers vanish
;;;;     A synchronous port has finished a goal round before `GOAL-SERVICE-CREATE'
;;;;     returns: the goal/change notification drives the reservation, the reserve
;;;;     queues the follow-up, and the follow-up drives the whole turn inline.
;;;;     `waitForGoal' and `waitForRequests' therefore have no subject and are not
;;;;     here; a case reads the goal or the request list directly.
;;;;   `vi.spyOn(…, 'method').mockImplementationOnce' is WITH-ONCE-STUB
;;;;     The original replaces one method for its first call.  This port replaces
;;;;     the global function through its FDEFINITION for the first call and restores
;;;;     the saved one inside the replacement, which is the same once-only seam.
;;;;   `'hang'' and `vi.waitFor' teardown cases are not expressible
;;;;     A `'hang'' entry waits to be aborted and a teardown awaits outstanding
;;;;     driver tasks; neither has a synchronous counterpart.  The cases that need
;;;;     them are recorded as skipped in the test file's header.

(in-package #:eikonal.harness.native.goal-round-driver/tests)

(def-suite goal-round-driver-suite
  :description "The same-session goal-round driver: reservation, race fences, cancellation, and durability checkpoints.")

(in-suite goal-round-driver-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun field (object key)
  "KEY's value in the string-keyed wire OBJECT, or NIL when absent."
  (getf object key))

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

(defun mount-goal-round-driver (ctx)
  "Mount the native goal-round driver over CTX, as the tree's row does.

The bridge mounts the service with `:provide nil', because the driver provides
nothing to the surrounding tree: it only observes it.  Every dependency is a
constructor argument resolved from that tree — HOST-SERVICE reads the agent
registry, the goal service, and the session store, while LISTENER-CAPABILITY
hands over the event registration the service retains a disposer for."
  (cordis:context-plugin
   ctx 'native-context-plugin
   (list :services
         (list (make-goal-round-driver-service
                :agents (host-service ctx +agents-service-name+)
                :goals (host-service ctx +goal-service-name+)
                :sessions (host-service ctx +sessions-service-name+)
                :on (listener-capability ctx)
                :logger (context-logger ctx)))
         :provide nil)))

(defun goals-of (ctx)
  "The goal service CTX provides."
  (host-service ctx +goal-service-name+))

(defun agents-of (ctx)
  "The agent registry CTX provides."
  (host-service ctx +agents-service-name+))

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defun active-context ()
  "A fresh root context: the original's `new Context()'.

A root context's fiber owns the built-in services' effects and is always active,
so a case registers its listeners directly on it and reads every mounted service
without an inject boundary getting in the way."
  (make-context))

(defun harness (&optional script)
  "Mount a real loop with only its model scripted, and answer a case's world.

The value is a plist holding the context, the scripted adapter, the live agent,
and the driver's own fiber."
  (let* ((ctx (active-context))
         (driver (progn
                   (mount-agent-loop-test-dependencies ctx)
                   (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx)
                   (mount-goal-round-driver ctx)))
         (loop-harness (mount-agent-loop-test-harness ctx))
         (adapter (make-instance 'scripted-adapter :script script))
         (agent (progn
                  (llm-register-adapter ctx (list "mock") adapter)
                  (harness.create loop-harness (mint "goal-session")
                                  (list :provider "mock" :model "mock")))))
    (list :ctx ctx :adapter adapter :agent agent :driver driver)))

(defun goal-of (test)
  "TEST's current goal, or NIL when none is current."
  (goal-service-get (goals-of (getf test :ctx)) (getf test :agent)))

(defun create-goal (test &rest request)
  "Create and arm a goal on TEST's agent and answer the created view."
  (goal-service-create (goals-of (getf test :ctx)) (getf test :agent) request))

(defun resume-goal (test ref)
  "Resume TEST's goal at REF."
  (goal-service-resume (goals-of (getf test :ctx)) (getf test :agent) ref))

(defun pause-goal (test ref)
  "Pause TEST's goal at REF."
  (goal-service-pause (goals-of (getf test :ctx)) (getf test :agent) ref))

(defun edit-goal (test ref request)
  "Edit TEST's goal at REF."
  (goal-service-edit (goals-of (getf test :ctx)) (getf test :agent) ref request))

(defun disarm-goal (test)
  "Disarm TEST's goal."
  (goal-service-disarm (goals-of (getf test :ctx)) (getf test :agent)))

(defun ref-of (goal)
  "GOAL's exact compare-and-set ref."
  (list :id (getf goal :id) :revision (getf goal :revision)))

(defun goals (test)
  "TEST's goal service."
  (goals-of (getf test :ctx)))

(defun agent-of (test)
  "TEST's live agent."
  (getf test :agent))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------
;; The driver cannot be tested without a model.  These fixtures are the original's
;; `ScriptedAdapter': a written-down script of chunks, one entry consumed per call,
;; and every call remembered for the case to inspect.

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script)
   (requests :initform '() :accessor scripted-adapter-requests))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served.

Each call shifts the next entry, so the nth model call gets the nth reply and an
exhausted script refuses the call.  An entry is a vector of chunks or a function
of the request answering one."))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (push options (scripted-adapter-requests adapter))
  (let ((entry (pop (scripted-adapter-script adapter))))
    (unless entry
      (error "ScriptedAdapter: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

(defun requests (test)
  "TEST's model calls, newest first, as the adapter recorded them."
  (scripted-adapter-requests (getf test :adapter)))

(defun requests-in-order (test)
  "TEST's model calls, oldest first."
  (reverse (requests test)))

(defun text-response (text)
  "One successful reply streaming TEXT and finishing on its own."
  (coerce (list (list :type :block-start :index 0 :block-type :text)
                (list :type :text-delta :index 0 :text text)
                (list :type :block-end :index 0
                      :block (list :type :text :text text))
                (list :type :finish :reason (list :kind :stop)))
          'vector))

(defun max-tokens-response (text)
  "One reply cut off at the model output limit."
  (coerce (list (list :type :block-start :index 0 :block-type :text)
                (list :type :text-delta :index 0 :text text)
                (list :type :block-end :index 0
                      :block (list :type :text :text text))
                (list :type :finish :reason (list :kind :max-tokens)))
          'vector))

(defun failed-response (message code)
  "One scripted reply that fails the call with CODE.

The original throws an `LlmError' from the async generator, which its runtime
normalizes into a terminal error finish.  Here the scripted entry is a function of
the request that signals, and this port's runtime normalizes an adapter failure
into the same terminal error finish."
  (lambda (options)
    (declare (ignore options))
    (error (make-llm-error message code))))

(defun request-text (request)
  "REQUEST's complete text content as one string, for ordering assertions."
  (let ((texts '()))
    (loop for message across (getf request :messages)
          do (loop for block across (message-content message)
                   when (eq (getf block :type) :text)
                     do (push (getf block :text) texts)))
    (format nil "~{~a~^~%~}" (nreverse texts))))

(defun request-texts (test)
  "TEST's model calls' text content, oldest first."
  (map 'list #'request-text (requests-in-order test)))

;;; ---------------------------------------------------------------------------
;;; Reading the session log and the inbox
;;; ---------------------------------------------------------------------------

(defun session-of (test)
  "TEST's agent's session."
  (agent-session (agent-of test)))

(defun session-event-list (test)
  "TEST's session events, oldest first."
  (coerce (session-events (session-of test) 0 nil :decode nil) 'list))

(defun request-reasons (test)
  "The `request/header' reasons in TEST's session, oldest first."
  (loop for event in (session-event-list test)
        when (eq (event-type event) :request/header)
          collect (getf (event-data event) :reason)))

(defun turn-end-kinds (test)
  "The `turn/end' reason kinds in TEST's session, oldest first."
  (loop for event in (session-event-list test)
        when (eq (event-type event) :turn/end)
          collect (getf (getf (event-data event) :reason) :kind)))

(defun admitted-rounds (test)
  "The positive goal-round numbers admitted into TEST's session, oldest first."
  (loop for event in (session-event-list test)
        when (and (eq (event-type event) :user/message)
                  (eq (getf (getf (event-data event) :source) :kind) :goal)
                  (let ((round (getf (getf (event-data event) :source) :round)))
                    (and (integerp round) (plusp round))))
          collect (getf (getf (event-data event) :source) :round)))

(defun turn-started-p (test)
  "Whether TEST's session recorded any `turn/start'."
  (some (lambda (event) (eq (event-type event) :turn/start))
        (session-event-list test)))

(defun next-turn-messages (test)
  "TEST's agent's queued next-turn messages."
  (inbox-next-turn (agent-inbox (agent-of test))))

(defun on-inbox-message (test listener)
  "Call LISTENER with each message inserted into TEST's agent's inbox."
  (context-on (getf test :ctx) 'agent/inbox/inserted
              (lambda (payload)
                (when (eq (getf payload :agent) (agent-of test))
                  (funcall listener (getf payload :message))))))

(defun on-claimed-message (test listener)
  "Call LISTENER with each message claimed for TEST's agent's next step."
  (context-on (getf test :ctx) 'agent/inbox/claimed
              (lambda (payload)
                (when (eq (getf payload :agent) (agent-of test))
                  (funcall listener (getf payload :message))))))

(defun message (text &optional source)
  "One identified user message holding TEXT."
  (create-user-message (vector (list :type :text :text text))
                       (or source (list :kind :user))))

;;; ---------------------------------------------------------------------------
;;; Stubbing generic functions
;;; ---------------------------------------------------------------------------

(defmacro with-fdefinition-stub ((name replacement) &body body)
  "Replace NAME's global function with REPLACEMENT for BODY, then restore it.

The original's `vi.spyOn(object, 'method')'; a Common Lisp generic function is one
global function here, so its FDEFINITION is the seam."
  (let ((saved (gensym "SAVED")))
    `(let ((,saved (fdefinition ',name)))
       (unwind-protect
            (progn (setf (fdefinition ',name) ,replacement)
                   ,@body)
         (setf (fdefinition ',name) ,saved)))))

(defmacro with-once-stub ((name replacement) &body body)
  "Replace NAME's global function with REPLACEMENT for its first call, then restore.

The original's `.mockImplementationOnce'; the saved function is put back inside the
replacement, so a second call reaches the original."
  (let ((saved (gensym "SAVED")))
    `(let ((,saved (fdefinition ',name)))
       (unwind-protect
            (progn
              (setf (fdefinition ',name)
                    (lambda (&rest args)
                      (setf (fdefinition ',name) ,saved)
                      (apply ,replacement args)))
              ,@body)
         (setf (fdefinition ',name) ,saved)))))

;;; ---------------------------------------------------------------------------
;;; Warning sink
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current case's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*."
  (logger-service-add-exporter
   ctx
   (make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) +log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current case's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (fiveam:run 'goal-round-driver-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness goal-round driver Common Lisp port~%" passed)
    (unless passed
      (error "The harness goal-round driver test suite failed."))
    passed))
