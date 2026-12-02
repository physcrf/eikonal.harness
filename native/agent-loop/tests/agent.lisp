;;;; agent.lisp --- the default driver over queued turns and step boundaries
;;;;
;;;; One test per upstream `it' in `agent.spec.ts'.  What the driver owes its
;;;; caller: input staged while idle opens no turn and wakes nothing, submitted
;;;; input does open one, the status feed carries one running and one idle
;;;; transition per completed turn, an explicitly empty attribution survives the
;;;; inbox, invalid input is refused before anything is logged, and a status
;;;; listener that throws is contained on both transitions.
;;;;
;;;; These cases build their agent through MAKE-REACT-LOOP-AGENT rather than the
;;;; loop plugin's factory, which is the next batch; the driver note in
;;;; `suite.lisp' says why.  One case also differs in mechanism: upstream holds a
;;;; pending `whenIdle' promise across a cancellation, and a synchronous port has
;;;; no such interval between the follow-up and the cancellation, so the
;;;; cancellation is delivered from inside the stream that is in flight — the
;;;; exact instant upstream's `cancel' reaches it.  That boundary is recorded in
;;;; the log's sixth section.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(test idle-inject-stages-context-durably-without-opening-a-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (agent-inject agent (user-text "context" :plugin "p"))
    ;; The staged message is the only thing in the log: no turn, no step, no call.
    (is (same (event-types (agent-session agent)) '(:agent/inbox/spliced)))
    (is (eq (agent-status agent) :idle))
    (is (zerop (length (mock-adapter-requests adapter))))
    (is (agent-when-idle agent))))

(test inject-preserves-an-explicitly-empty-plugin-source
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (agent-inject agent (user-text "empty plugin source" :plugin ""))
    (let ((injected (car (last (coerce (session-events (agent-session agent) 0 nil :decode nil) 'list)))))
      (is (eq (event-type injected) :agent/inbox/spliced))
      ;; An empty name is a name, not an absent one: it survives the append.
      (is (same (list :kind :plugin :plugin "")
                (message-source (aref (getf (event-data injected) :inserted) 0)))))))

(test emits-exact-inserted-claimed-and-discarded-inbox-messages
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "inbox-events" adapter))
         (inserted '())
         (claimed '())
         (discarded '())
         (lifecycle '()))
    (context-on ctx 'session/event
                (lambda (session event)
                  (when (and (eq session (agent-session agent))
                             (eq (event-type event) :turn/start))
                    (push "turn/start" lifecycle))))
    (context-on ctx :agent/inbox/inserted
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push (list :message (getf payload :message)) inserted))))
    (context-on ctx :agent/inbox/claimed
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push "agent/inbox/claimed" lifecycle)
                    (push (list :message (getf payload :message)
                                :turn (getf payload :turn))
                          claimed))))
    (context-on ctx :agent/inbox/discarded
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push (list :message (getf payload :message)) discarded))))
    (let ((context (user-text "discard me" :plugin "test"))
          (prompt (user-text "run")))
      (agent-inject agent context)
      (inbox-remove (agent-inbox agent) (message-id context))
      (agent-followup agent prompt)
      (is (same (nreverse inserted) (list (list :message context)
                                          (list :message prompt))))
      (is (same (nreverse discarded) (list (list :message context))))
      (is (same (nreverse claimed) (list (list :message prompt :turn 1))))
      ;; The turn boundary is what opens the turn, and the claim follows it.
      (is (same (nreverse lifecycle) '("turn/start" "agent/inbox/claimed"))))))

(test inject-refuses-invalid-input-before-enqueue
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (is (signalled-with
         "non-JSON-serializable"
         (lambda ()
           ;; A ratio is a number JSON has no spelling for, which is this port's
           ;; stand-in for the original's BigInt.
           (agent-inject agent
                         (unchecked-user-message
                          (vector (list :type :text :text "x" :bad 1/2)))))))
    (is (zerop (length (session-events (agent-session agent) 0 nil :decode nil))))))

(test steer-while-idle-becomes-a-woken-prompt-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (agent-steer agent (user-text "steer idle" :plugin "test"))
    ;; Steering wakes the driver, so the message reaches the model.
    (is (member :user/message (event-types (agent-session agent))))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test emits-one-running-and-one-idle-transition-per-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter))
         (statuses '()))
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push (getf payload :status) statuses))))
    (agent-followup agent (user-text "hi"))
    (is (same (nreverse statuses) '(:running :idle)))))

(test accepts-a-typed-message-on-the-send-path
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter))
         (message (make-user-message
                   (vector (list :type :text :text "typed"))
                   (list :kind :user))))
    (agent-followup agent message)
    (is (member :user/message (event-types (agent-session agent))))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test when-idle-reports-idle-without-active-work
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (is (agent-when-idle agent))
    (is (eq (agent-status agent) :idle))))

(test when-idle-reports-active-work-until-an-explicit-cancellation
  ;; Upstream hangs the stream and cancels from the case body while `whenIdle' is
  ;; still pending, then resolves it.  A synchronous port has no interval between
  ;; the follow-up and the cancellation, so the stream itself observes both facts
  ;; and delivers the cancellation — which is the moment upstream's `cancel'
  ;; reaches it.
  (let* ((holder (list nil))
         (observed '())
         (adapter (make-instance
                   'mock-adapter
                   :script (list (lambda (options)
                                   (declare (ignore options))
                                   (let ((agent (first holder)))
                                     (push (list (agent-when-idle agent)
                                                 (agent-status agent))
                                           observed)
                                     (agent-cancel agent (list :kind :user)))
                                   (text-response "")))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter)))
    (setf (first holder) agent)
    (agent-followup agent (user-text "queued"))
    ;; The cancellation arrived with the turn still in flight.
    (is (same (nreverse observed) '((nil :running))))
    (is (eq (agent-status agent) :idle))
    (is (agent-when-idle agent))))

(test contains-a-throwing-status-listener-on-both-transitions
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (driver-ctx))
         (agent (driver-agent ctx "a1" adapter))
         (*warnings* '()))
    (capture-logger-warnings ctx)
    (context-on ctx :agent/status
                (lambda (payload)
                  (error "bad ~a listener" (getf payload :status))))
    (agent-followup agent (user-text "go"))
    ;; A broken observer costs the transition nothing.
    (is (eq (agent-status agent) :idle))
    (is (warned-about-p "agent event \"agent/status\" listener threw"))))
