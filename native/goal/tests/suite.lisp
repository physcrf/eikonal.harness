;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first mounts the composition every case
;;;; drives — the session store, the projection registry, the agent registry, and
;;;; the goal service — and hands back a store-published session with a live agent
;;;; over it, which is what the original's `harness' does: `session/event' is a
;;;; store publication, so a detached session would never reach the service's
;;;; listener.  The second builds detached sessions and change payloads, which is
;;;; what the replay-validation cases fold.

(in-package #:eikonal.harness.native.goal/tests)

(def-suite goal-suite
  :description "The goal projection and service: strict replay, compare-and-set mutations, activation, and HMR.")

(in-suite goal-suite)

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

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun activation-cause (condition)
  "CONDITION with the compat adapter's native-context activation wrapper peeled away.

The native service resolves its configuration in ACTIVATE and signals the
deployment's own refusal; the adapter's native context start wraps that in
SERVICE-ACTIVATION-FAILED before the Cordis fiber records it.  A failure case
unwraps back to the condition the source suite asserted, so the module's own class
and sentence stay the observable facts."
  (if (typep condition 'service-activation-failed)
      (activation-cause (service-activation-failed-cause condition))
      condition))

(defun error-code-of (thunk)
  "The goal code THUNK's refusal carries, or NIL when it signalled none.

The original matches a typed failure by `code'; a class per code makes the same
answer readable as a slot."
  (let ((condition (activation-cause (signalled-condition thunk))))
    (and condition (typep condition 'goal-error) (goal-error-code condition))))

(defun field (object key)
  "KEY's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object key))

(defun %with (plist key value)
  "PLIST with KEY bound to VALUE, the original's object spread.

The entry keeps its position, so the result reads like the object literal the
original wrote, and deep comparison ignores the order anyway."
  (let ((copy (copy-list plist)))
    (setf (getf copy key) value)
    copy))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*.

The scoped dispatcher reports a broken listener through the context logger, so an
exporter whose threshold admits WARN is the only way to observe it."
  (logger-service-add-exporter
   ctx
   (make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) +log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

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

(defun store-of (ctx)
  "The session store mounted on CTX."
  (context-get ctx +sessions-service-name+))

(defun registry-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun agents-of (ctx)
  "The agent registry mounted on CTX."
  (context-get ctx +agents-service-name+))

(defun goals-of (ctx)
  "The goal service CTX provides."
  (context-get ctx +goal-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and agents
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defclass test-agent (agent)
  ()
  (:documentation
   "A live agent over one session whose INJECT refuses, as the original's stubs do.

The goal service must never persist through agent injection, so an inject that
throws is the honest default; a case that needs a recording agent subclasses it."))

(defmethod agent-inject ((subject test-agent) message)
  "Refuse: the goal service persists through the session log, not the agent."
  (declare (ignore message))
  (error "goal tests do not inject model context"))

(defun live-agent (ctx session)
  "Register a registry-compatible live agent over SESSION and answer it."
  (let ((agent (make-instance 'test-agent
                              :id (session-id session)
                              :session session
                              :inbox (make-instance 'inbox)
                              :ctx ctx)))
    (agent-registry-register (agents-of ctx) ctx agent)
    agent))

(defun harness (&key config (with-goal t) id)
  "Mount the composition and answer (VALUES CTX AGENT SESSION)."
  (let ((ctx (make-context)))
    (plug ctx 'session-store)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (when with-goal
      (mount-native-goal ctx :config config))
    (let* ((session (session-store-create (store-of ctx) ctx
                                          (or id (mint "goal-test"))))
           (agent (live-agent ctx session)))
      (values ctx agent session))))

(defun detached-agent-harness (id &optional seed)
  "Mount the composition without a store and answer (VALUES CTX AGENT SESSION).

The session is detached, so it publishes no `session/event'; this is the shape a
seeded resume has, where the fold alone reconstructs the goal."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (mount-native-goal ctx)
    (let* ((session (if seed
                        (session-create id :seed seed)
                        (session-create id)))
           (agent (live-agent ctx session)))
      (values ctx agent session))))

;;; ---------------------------------------------------------------------------
;;; Snapshots
;;; ---------------------------------------------------------------------------

(defun snapshot-of (ctx session)
  "The projection snapshot the registry serves for SESSION."
  (session-projection-registry-snapshot (registry-of ctx) session))

(defun tail-values (ctx session)
  "The client view map in SESSION's snapshot."
  (getf (snapshot-of ctx session) :values))

(defun tail-as-of-seq (ctx session)
  "The as-of sequence number SESSION's snapshot was built at."
  (getf (snapshot-of ctx session) :as-of-seq))

(defun tail-goal (ctx session)
  "The `goal' client view in SESSION's snapshot, or NIL."
  (field (tail-values ctx session) "goal"))

(defun goal-key-present-p (ctx session)
  "Whether SESSION's snapshot carries a `goal' key at all."
  (nth-value 1 (json-object-field (tail-values ctx session) "goal")))

(defun goal-unit-state (ctx session)
  "The `goal' host state the registry holds for SESSION, or NIL."
  (session-projection-registry-state-of (registry-of ctx) session
                                        +goal-projection-key+))

;;; ---------------------------------------------------------------------------
;;; Events and turns
;;; ---------------------------------------------------------------------------

(defun %event (type seq data)
  "One hand-built session event, which the pure fold reads as a plist."
  (list :type type :seq seq :data data))

(defun message (text)
  "One identified user message holding TEXT."
  (create-user-message (vector (list :type :text :text text)) (list :kind :user)))

(defun plugin-message (text)
  "One identified plugin-sourced message holding TEXT."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :plugin :plugin "test")))

(defun goal-message (text goal-id revision round)
  "One identified user message attributed to a goal round."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :goal :goal-id goal-id
                             :revision revision :round round)))

(defun seed-message (session)
  "Append one paginable user message so the projection tail is non-degenerate."
  (session-append session :user/message (message "hi") :surface-op :append))

(defun append-injection (session &optional (text "unrelated pending context"))
  "Record one next-step injection, the shape INBOX-APPEND writes.

The original goes through a test inbox stub; this port writes the durable
`agent/inbox/spliced' record the stub would write."
  (session-append session :agent/inbox/spliced
                  (list :target :next-step :start 0
                        :inserted (vector (plugin-message text)))))

(defun next-turn (session)
  "The next balanced test-fixture turn number."
  (1+ (loop for event across (session-events session 0 nil :decode nil)
            when (eq (event-type event) :turn/start)
              maximize (getf (event-data event) :turn) into highest
            finally (return (or highest 0)))))

(defun append-round (session ref round)
  "Append one admitted goal round as a balanced user-message turn."
  (let ((turn (next-turn session)))
    (session-append session :turn/start (list :turn turn))
    (session-append session :user/message
                    (goal-message (format nil "round ~d" round)
                                  (getf ref :id) (getf ref :revision) round)
                    :surface-op :append)
    (session-append session :turn/end
                    (list :turn turn :reason (list :kind :completed)))))

(defun durable-changes (session)
  "SESSION's `goal/change' events, in log order."
  (remove-if-not (lambda (event) (eq :goal/change (event-type event)))
                 (coerce (session-events session 0 nil :decode nil) 'list)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

;;; ---------------------------------------------------------------------------
;;; Error vocabulary
;;; ---------------------------------------------------------------------------

(test every-goal-error-class-registers-a-code
  ;; The macro records each definition, and the walk reaches classes defined
  ;; after this test's package loaded, so the assertion covers the whole family
  ;; rather than a hand-kept list.
  (let ((registry (harness-error-registrations)))
    (labels ((walk (class)
               (dolist (child (sb-mop:class-direct-subclasses class))
                 (let* ((name (class-name child))
                        (entry (find name registry
                                     :key #'harness-error-registration-name)))
                   (is (not (null entry)) "~s is not registered" name)
                   (when entry
                     (let ((code (harness-error-registration-code entry)))
                       (is (stringp code))
                       (is (plusp (length code)))
                       (is (string= (string-upcase code) code))))
                   (walk child)))))
      (walk (find-class 'goal-error)))
    (let ((base (find 'goal-error registry :key #'harness-error-registration-name)))
      (is (not (null base)))
      (is (eq t (harness-error-registration-abstract base))))))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge
;;; ---------------------------------------------------------------------------
;;; The tree row still mounts the legacy GOAL-SERVICE provider while consumers
;;; switch their imports, so the two directions are exercised here: the native
;;; generics over an object of the legacy service class, and the legacy plain
;;; functions over a native service.

(test native-generics-run-over-the-legacy-provider
  "A native consumer holding the object the tree still provides sees no difference."
  (let ((ctx (make-context)))
    (plug ctx 'session-store)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (let* ((legacy (make-instance 'eikonal.harness.goal.goal:goal-service
                                  :ctx ctx :config nil))
           (session (session-store-create (store-of ctx) ctx
                                          (mint "goal-legacy-provider")))
           (agent (live-agent ctx session)))
      ;; The key a consumer resolves is one symbol under both spellings.
      (is (eq eikonal.harness.goal.goal:+goal-service-name+ +goal-service-name+))
      (is (eq legacy (goals-of ctx)))
      (let ((goal (goal-service-create legacy agent
                                       (list :objective "legacy provider"))))
        (is (matches goal (list :objective "legacy provider"
                                :revision 1
                                :activation :armed)))
        (is (matches (goal-service-get legacy agent)
                     (list :id (getf goal :id) :activation :armed)))
        (is (eq :paused (getf (goal-service-pause legacy agent goal) :phase)))))))

(test legacy-functions-run-over-the-native-provider
  "A legacy caller holding a native service sees the same state."
  (multiple-value-bind (ctx agent) (harness)
    (let ((service (goals-of ctx)))
      (is (typep service 'goal-service))
      (let ((created (eikonal.harness.goal.goal:goal-service-create
                      service agent (list :objective "native provider"))))
        (is (matches (goal-service-get service agent)
                     (list :id (getf created :id)
                           :objective "native provider"
                           :activation :armed)))
        (let ((paused (eikonal.harness.goal.goal:goal-service-pause
                       service agent created)))
          (is (eq :paused (getf paused :phase)))
          (is (matches (goal-service-get service agent)
                       (list :revision (getf paused :revision)))))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests goal-suite "Harness goal Common Lisp port")
