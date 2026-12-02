;;;; interception.lisp --- the seams a native hook plugin programs against
;;;;
;;;; Port of `interception.spec.ts' (upstream 813 lines, 23 cases).  The subject is
;;;; the interception taxonomy: the `agent/pre-step' waterfall and the decisions it
;;;; answers, the `agent/created' announcement, the `tools/pre-execute' denial, and
;;;; the `tools/post-execute' decisions whose `additionalContexts' buffer across one
;;;; step.  A native hook is an ordinary plugin on those four events — no protocol,
;;;; no external command, no `hook/*' log row — which is what the last group's worked
;;;; example builds and then proves by disposing its fiber.
;;;;
;;;; Differences from the original, all of them consequences of one design
;;;; divergence: this port's driver runs to convergence inside the call that woke it,
;;;; where the original's yields at its first await.
;;;;
;;;;   A staged send is made from inside the listener, not from the case body
;;;;     Six cases stage an `inject', a `steer', or a later `followup' and then read
;;;;     the staging while the turn is still parked in its pre-step.  Upstream parks
;;;;     the turn on a `Promise.withResolvers' gate the case body holds, so the body
;;;;     acts from outside; here the same state is read from inside the listener, one
;;;;     line before the decision it belongs to.  The gate itself is not ported — a
;;;;     synchronous waterfall has no suspension point to hold open, the divergence
;;;;     `tests/cancel.lisp' records for its own landing windows.
;;;;
;;;;   `waitForIdle' has no counterpart
;;;;     `FOLLOWUP' drives its turn to the end before it answers, so the await
;;;;     upstream writes is already satisfied and the case reads the state directly.
;;;;
;;;;   A frozen input is not ported, only its clone claim
;;;;     Upstream asserts the published message is `deepFreeze'd', is not the
;;;;     caller's object, and that mutating it throws a `TypeError'.  This port's
;;;;     `DEEP-FREEZE' is the identity function, so nothing is frozen and no
;;;;     mutation can throw.  The case keeps the other half of the same claim: the
;;;;     listener is handed a value equal to the caller's that is not the caller's
;;;;     own object, because `SESSION-APPEND' snapshots the payload and the inbox
;;;;     projects the log's copy.  The decision's messages are what the log records,
;;;;     under the caller's own source.
;;;;
;;;;   A durable-append failure is provoked by unrepresentable input
;;;;     Upstream spies on `session.append' and makes it throw once.  This port's
;;;;     append is a function rather than a method, so the case reaches the same
;;;;     boundary — the inbox's own durable record — with a message the append
;;;;     itself refuses, which is exactly where `AGENT-FOLLOWUP' stands.
;;;;
;;;;   A start source is a keyword
;;;;     `source' is a string upstream and a keyword here, the spelling the registry
;;;;     announces and the session store validates.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Reading a driven session
;;; ---------------------------------------------------------------------------

(defun user-messages (session)
  "SESSION's recorded user messages, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :user/message)
          collect (event-data event)))

(defun first-text (message)
  "MESSAGE's first block text, or NIL for a message that carries none."
  (let ((content (message-content message)))
    (and (plusp (length content)) (content-block-text (aref content 0)))))

(defun message-texts (messages)
  "The first text of each of MESSAGES."
  (mapcar #'first-text messages))

(defun plugin-messages (session)
  "SESSION's recorded messages attributed to a plugin, oldest first."
  (remove-if-not (lambda (message) (eq :plugin (getf (message-source message) :kind)))
                 (user-messages session)))

(defun turn-boundaries (session)
  "SESSION's turn boundaries, oldest first."
  (remove-if-not (lambda (type) (member type '(:turn/start :turn/end)))
                 (event-types session)))

(defun hook-events (session)
  "SESSION's events in the `hook/' namespace, which a native plugin never needs."
  (remove-if-not (lambda (type) (eql 0 (search "HOOK/" (string type))))
                 (event-types session)))

(defun json-of (value)
  "VALUE's JSON spelling, which is how a case reads a request without walking it."
  (eikonal.harness.util.json:json-stringify value))

(defun messages-json (adapter index)
  "The messages of the INDEXth request ADAPTER served, as JSON."
  (json-of (getf (nth-request adapter index) :messages)))

(defun inbox-texts (pending)
  "The first text of every message in the pending list PENDING."
  (message-texts (coerce pending 'list)))

(defun two-call-response (calls)
  "One scripted reply issuing CALLS — `(id name args)' triples — in a single step.

The shape the original's `twoCalls' writes out by hand: a block-start/block-end
pair per call, then usage and a `tool-calls' finish.  No delta arrives, so the
assembled block is the `block-end' payload itself."
  (let ((chunks '()))
    (loop for (id name args) in calls
          for index from 0
          do (setf chunks
                   (append chunks
                           (list (list :type :block-start :index index
                                       :block-type :tool-call)
                                 (list :type :block-end :index index
                                       :block (list :type :tool-call
                                                    :id id :name name
                                                    :arguments (json-of args)))))))
    (coerce (append chunks
                    (list (list :type :usage
                                :usage (list :input-tokens 5 :output-tokens 5))
                          (list :type :finish :reason (list :kind :tool-calls))))
            'vector)))

(defun danger-tool (ctx ran)
  "Register the `danger' tool these cases deny, recording its run in RAN.

RAN is a cons, because a tool body is a closure and a case reads what it set."
  (tool-runtime-register
   (tools-of ctx) ctx
   (define-content-tool-fixture
     (list :name "danger"
           :description "danger"
           :parameters +empty-object+
           :execute (lambda (args exec)
                      (declare (ignore args exec))
                      (setf (car ran) t)
                      (vector (list :type :text :text "should not run")))))))

(defun composite-tool (ctx)
  "Register the `composite' tool whose body defers two contexts of its own."
  (tool-runtime-register
   (tools-of ctx) ctx
   (define-content-tool-fixture
     (list :name "composite"
           :description "composite"
           :parameters +empty-object+
           :execute (lambda (args exec)
                      (declare (ignore args))
                      (funcall (execution-defer-context exec)
                               (user-text "nested-a" :plugin "a"))
                      (funcall (execution-defer-context exec)
                               (user-text "nested-b" :plugin "b"))
                      (vector (list :type :text :text "outer result")))))))

(defun source-text (source)
  "SOURCE's keyword spelling, which is how a hook reports the lifecycle it saw."
  (string-downcase (string source)))

;;; ---------------------------------------------------------------------------
;;; agent/pre-step
;;; ---------------------------------------------------------------------------

(test a-default-enter-records-the-prompt-unchanged
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (seen '()))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (when (eq agent (getf payload :agent))
                    (let ((messages (getf payload :messages)))
                      (when (plusp (length messages))
                        (push (first-text (aref messages 0)) seen))))
                  (funcall next)))
    (agent-followup agent (user-text "hello"))
    (is (same '("hello") (nreverse seen)))
    (is (same '("hello") (message-texts (user-messages (agent-session agent)))))))

(test pre-step-reports-the-request-coordinates
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "echo" '(:text "hi"))
                                               (text-response "done"))))
         (ctx (plugin-ctx))
         (seen '()))
    (register-echo ctx)
    (let ((agent (plugin-agent ctx "prompt-coordinates" adapter)))
      (context-on ctx :agent/pre-step
                  (lambda (payload next)
                    (when (eq agent (getf payload :agent))
                      (push (list (getf payload :turn) (getf payload :step)
                                  (length (getf payload :messages)))
                            seen))
                    (funcall next)))
      (agent-followup agent (user-text "hello"))
      ;; The initial prompt is one message at 1/1; the tool continuation is a step
      ;; with no claimed input at all.
      (is (same '((1 1 1) (1 2 0)) (nreverse seen))))))

(test pre-step-publishes-the-callers-input-without-replacing-it
  ;; The half of upstream's frozen-input case that has a counterpart here: the
  ;; published message equals the caller's and is not the caller's own object, and
  ;; the decision's messages are what the log records under the caller's own source.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "owned-input" adapter))
         (observed '())
         (input (create-user-message (vector (list :type :text :text "accepted text"))
                                     (list :kind :plugin :plugin "accepted source"))))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore next))
                  (let ((messages (getf payload :messages)))
                    (push (aref messages 0) observed)
                    (list :kind :enter :messages messages))))
    (agent-followup agent input)
    (is (same (list (encode-message input)) observed))
    (is (not (eq input (first observed))))
    (let ((recorded (first (user-messages (agent-session agent)))))
      (is (same (encode-message input) recorded))
      (is (same (vector (list :type :text :text "accepted text"))
                (message-content recorded)))
      (is (same (list :kind :plugin :plugin "accepted source")
                (message-source recorded))))))

(test an-enter-decision-with-content-rewrites-the-prompt-before-it-is-recorded
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore next))
                  (list :kind :enter
                        :messages (vector (plist-merge
                                           (aref (getf payload :messages) 0)
                                           :content (vector (list :type :text
                                                                  :text "REWRITTEN")))))))
    (agent-followup agent (user-text "original"))
    (is (same '("REWRITTEN") (message-texts (user-messages (agent-session agent)))))
    ;; The rewritten prompt is what reached the model.
    (is (contains "REWRITTEN" (messages-json adapter 0)))
    (is (not (contains "original" (messages-json adapter 0))))))

(test an-enter-decision-adds-separately-sourced-context-to-the-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore next))
                  (list :kind :enter
                        :messages (concatenate
                                   'vector (getf payload :messages)
                                   (vector (user-text "<system-reminder>extra ctx</system-reminder>"
                                                      :plugin "test"))))))
    (agent-followup agent (user-text "go"))
    (let* ((recorded (user-messages (agent-session agent)))
           (user-message (find-if (lambda (message)
                                    (eq :user (getf (message-source message) :kind)))
                                  recorded))
           (context-message (find-if (lambda (message)
                                       (eq :plugin (getf (message-source message) :kind)))
                                     recorded)))
      (is (not (null user-message)))
      (is (same (vector (list :type :text
                              :text "<system-reminder>extra ctx</system-reminder>"))
                (message-content context-message)))
      (is (same (list :kind :plugin :plugin "test")
                (message-source context-message)))
      (is (contains "extra ctx" (messages-json adapter 0))))))

(test a-completed-turn-whose-pending-input-is-rewritten-to-empty-opens-no-step
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "empty-completed-continuation" adapter)))
    (context-on ctx :agent/turn-stopping
                (lambda (payload)
                  (agent-inject (getf payload :agent)
                                (user-text "pending context" :plugin "test"))))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (let ((decision (funcall next)))
                    (if (or (eql 1 (getf payload :step))
                            (eq (getf decision :kind) :reject))
                        decision
                        (list :kind :enter :messages #())))))
    (agent-followup agent (user-text "finish once"))
    ;; The injected context was claimed by the next step and then withdrawn, so the
    ;; turn closed without a second model call.
    (is (= 1 (length (served-requests adapter))))
    (is (= 1 (count :step/start (event-types (agent-session agent)))))))

(test a-reject-closes-the-claimed-prompt-turn-without-a-step
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not run"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (reasons '()))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore payload next))
                  (list :kind :reject)))
    (context-on ctx 'session/event
                (lambda (session event)
                  (when (and (eq session (agent-session agent))
                             (eq (event-type event) :turn/end))
                    (push (getf (event-data event) :reason) reasons))))
    (agent-followup agent (user-text "do something"))
    (is (zerop (length (served-requests adapter))))
    (is (same '(:turn/start :turn/end) (turn-boundaries (agent-session agent))))
    (is (null (member :user/message (event-types (agent-session agent)))))
    (is (null (member :step/start (event-types (agent-session agent)))))
    (is (same '((:kind :blocked)) (nreverse reasons)))))

(test input-staged-during-pre-step-joins-the-turn-as-its-next-step
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "pre-step-outbox" adapter))
         (observed '())
         (first t))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore payload))
                  (if first
                      (progn
                        (setf first nil)
                        ;; Read with the claim already spent and the turn open.
                        (push (list (agent-status agent)
                                    (and (member :turn/start
                                                 (event-types (agent-session agent)))
                                         t)
                                    (length (inbox-next-step (agent-inbox agent))))
                              observed)
                        (agent-inject agent (user-text "attached context" :plugin "test"))
                        (agent-steer agent (user-text "pre-step steering"))
                        (push (list (length (inbox-next-step (agent-inbox agent)))
                                    (and (null (member :user/message
                                                       (event-types (agent-session agent))))
                                         t))
                              observed)
                        (funcall next))
                      (funcall next))))
    (agent-followup agent (user-text "entered prompt"))
    (is (same '((:running t 0) (2 t)) (nreverse observed)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (zerop (length (inbox-next-step (agent-inbox agent)))))
    (let ((session (agent-session agent)))
      ;; The staged pair is recorded after the claimed prompt, as the next step.
      (is (same '(:turn/start :user/message :user/message :user/message)
                (remove-if-not (lambda (type) (member type '(:turn/start :user/message)))
                               (event-types session))))
      (is (same '("entered prompt" "attached context" "pre-step steering")
                (message-texts (user-messages session)))))
    (is (contains "entered prompt" (messages-json adapter 0)))
    (is (not (contains "attached context" (messages-json adapter 0))))
    (is (not (contains "pre-step steering" (messages-json adapter 0))))
    (is (contains "attached context" (messages-json adapter 1)))
    (is (contains "pre-step steering" (messages-json adapter 1)))))

(test input-staged-after-a-rejected-batch-survives-into-the-next-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "retried"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "blocked-pre-step-outbox" adapter))
         (dispose (context-on ctx :agent/pre-step
                              (lambda (payload next)
                                (declare (ignore payload next))
                                (agent-inject agent
                                              (user-text "staged context" :plugin "test"))
                                (agent-steer agent (user-text "staged steering"))
                                (list :kind :reject)))))
    (agent-followup agent (user-text "blocked prompt"))
    (is (same '("staged context" "staged steering")
              (inbox-texts (inbox-next-step (agent-inbox agent)))))
    (is (same '(:turn/start :turn/end) (turn-boundaries (agent-session agent))))
    (is (null (served-requests adapter)))
    (funcall dispose)
    (agent-followup agent (user-text "resume"))
    (is (= 3 (length (user-messages (agent-session agent)))))
    (is (not (contains "blocked prompt" (messages-json adapter 0))))
    (is (contains "staged context" (messages-json adapter 0)))
    (is (contains "staged steering" (messages-json adapter 0)))))

(test later-queued-work-survives-a-rejected-step
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "continued")
                                               (text-response "wake reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "rejected-pre-step-order" adapter)))
    ;; Upstream queues the later prompt from the case body while the first turn is
    ;; parked in its pre-step; the same staging happens here one line earlier.
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (let ((decision (funcall next)))
                    (if (contains "blocked prompt" (json-of (getf payload :messages)))
                        (list :kind :reject)
                        decision))))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (when (contains "blocked prompt" (json-of (getf payload :messages)))
                    (agent-inject agent
                                  (user-text "earlier state change" :plugin "test"))
                    (agent-steer agent (user-text "earlier steering"))
                    (agent-followup agent (user-text "later prompt")))
                  (funcall next)))
    (agent-followup agent (user-text "blocked prompt"))
    (is (same '(:turn/start :turn/end) (turn-boundaries (agent-session agent))))
    (is (same '("earlier state change" "earlier steering")
              (inbox-texts (inbox-next-step (agent-inbox agent)))))
    (is (same '("later prompt") (inbox-texts (inbox-next-turn (agent-inbox agent)))))
    (is (null (served-requests adapter)))
    ;; A wake claims both lists, and the blocked prompt is not among them.
    (agent-followup agent (user-text "wake"))
    (is (contains "earlier state change" (messages-json adapter 0)))
    (is (contains "earlier steering" (messages-json adapter 0)))
    (is (contains "later prompt" (messages-json adapter 0)))
    (is (not (contains "blocked prompt" (messages-json adapter 0))))))

(test context-only-injection-staged-after-pre-step-began-survives
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "continued"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "rejected-pre-step-context" adapter))
         (dispose (context-on ctx :agent/pre-step
                              (lambda (payload next)
                                (declare (ignore payload next))
                                (agent-inject agent
                                              (user-text "independent context" :plugin "test"))
                                (list :kind :reject)))))
    (agent-followup agent (user-text "blocked prompt"))
    (is (null (member :user/message (event-types (agent-session agent)))))
    (is (same '("independent context")
              (inbox-texts (inbox-next-step (agent-inbox agent)))))
    (is (null (served-requests adapter)))
    (funcall dispose)
    (agent-followup agent (user-text "wake"))
    (is (contains "independent context" (messages-json adapter 0)))
    (is (not (contains "blocked prompt" (messages-json adapter 0))))))

(test inbox-state-is-unchanged-when-the-durable-append-fails
  (let* ((adapter (make-instance 'mock-adapter :script '()))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "rejected-pre-step-append-failure" adapter)))
    (is (signalled-with "non-JSON-serializable"
                        (lambda ()
                          ;; A ratio is a number JSON has no spelling for, which is
                          ;; this port's stand-in for the original's BigInt.
                          (agent-followup agent
                                          (unchecked-user-message
                                           (vector (list :type :text :text "x"
                                                         :bad 1/2)))))))
    (is (zerop (length (session-events (agent-session agent) 0 nil :decode nil))))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (zerop (length (inbox-next-step (agent-inbox agent)))))
    (is (eq :idle (agent-status agent)))))

(test a-blocked-prompt-preserves-the-adjacent-queued-prompt
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "safe reply")
                                               (text-response "wake reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (reasons '()))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (if (contains "secret" (json-of (getf payload :messages)))
                      (progn (agent-followup agent (user-text "safe"))
                             (list :kind :reject))
                      (funcall next))))
    (context-on ctx 'session/event
                (lambda (session event)
                  (when (and (eq session (agent-session agent))
                             (eq (event-type event) :turn/end))
                    (push (getf (event-data event) :reason) reasons))))
    (agent-followup agent (user-text "secret"))
    (is (zerop (length (user-messages (agent-session agent)))))
    (is (null (served-requests adapter)))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (= 1 (count :turn/end (event-types (agent-session agent)))))
    (is (same '((:kind :blocked)) (nreverse reasons)))
    (is (same '("safe") (inbox-texts (inbox-next-turn (agent-inbox agent)))))
    (agent-followup agent (user-text "wake"))
    (is (contains "safe" (messages-json adapter 0)))
    (is (not (contains "secret" (messages-json adapter 0))))))

(test a-throwing-pre-step-listener-reports-the-driver-error-and-retains-adjacent-work
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "after"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (errors '())
         (statuses '())
         (threw nil))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore next))
                  (unless threw
                    (setf threw t)
                    ;; Queued at the same boundary the original queues it from.
                    (agent-followup agent (user-text "second"))
                    (error "prompt hook broke"))
                  (list :kind :enter :messages (getf payload :messages))))
    (context-on ctx :agent/error
                (lambda (payload)
                  (when (eq agent (getf payload :agent))
                    (push (getf payload :error) errors))))
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (eq agent (getf payload :agent))
                    (push (getf payload :status) statuses))))
    (agent-followup agent (user-text "first"))
    (is (= 1 (length errors)))
    (is (contains "prompt hook broke" (princ-to-string (first errors))))
    (let ((session (agent-session agent)))
      (is (= 1 (count :turn/start (event-types session))))
      (is (= 1 (count :turn/end (event-types session)))))
    (let ((reason (first (turn-end-reasons (agent-session agent)))))
      (is (eq :error (getf reason :kind)))
      (is (contains "prompt hook broke" (getf (getf reason :error) :message)))
      (is (equal "UNKNOWN" (getf (getf reason :error) :code))))
    (is (same '(:running :idle) (nreverse statuses)))
    (is (null (served-requests adapter)))
    (is (same '("second") (inbox-texts (inbox-next-turn (agent-inbox agent)))))))

;;; ---------------------------------------------------------------------------
;;; agent/created
;;; ---------------------------------------------------------------------------

(test agent-created-fires-once-with-a-startup-source
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (sources '()))
    (context-on ctx :agent/created
                (lambda (payload) (push (getf payload :source) sources)))
    (let ((agent (plugin-agent ctx "a1" adapter)))
      ;; Announced before the first turn, and only once.
      (is (same '(:startup) (reverse sources)))
      (is (null (member :turn/start (event-types (agent-session agent)))))
      (agent-followup agent (user-text "go"))
      (is (same '(:startup) (reverse sources))))))

(test a-creation-listener-can-inject-context-the-first-request-sees
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx)))
    (context-on ctx :agent/created
                (lambda (payload)
                  (agent-inject (getf payload :agent)
                                (user-text "session preamble" :plugin "test"))))
    (let ((agent (plugin-agent ctx "a1" adapter)))
      (agent-followup agent (user-text "go"))
      ;; The injected context reached the model on the first (only) request, and is
      ;; recorded with the plugin source rather than mislabeled as a user prompt.
      (is (contains "session preamble" (messages-json adapter 0)))
      (let ((injected (plugin-messages (agent-session agent))))
        (is (same '("session preamble") (message-texts injected)))
        (is (same (list :kind :plugin :plugin "test") (message-source (first injected))))))))

(test a-throwing-creation-listener-rolls-the-agent-back-before-its-first-turn
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (broken (make-condition 'simple-error
                                 :format-control "creation hook broke"
                                 :format-arguments '())))
    (llm-register-adapter ctx (list "mock") adapter)
    (context-on ctx :agent/created
                (lambda (payload) (declare (ignore payload)) (error broken)))
    (let ((condition (signalled-condition
                      (lambda ()
                        (agent-loop-create (loop-service ctx) "a1" +mock-route+)))))
      ;; The listener's own condition is what the creation fails with.
      (is (eq broken condition)))
    (is (null (agents-in ctx)))
    (is (null (sessions-in ctx)))
    (is (null (served-requests adapter)))))

;;; ---------------------------------------------------------------------------
;;; tool additionalContexts buffering across a step
;;; ---------------------------------------------------------------------------

(test tool-contexts-are-appended-only-after-every-tool-result
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (two-call-response
                                                (list (list "c1" "echo" '(:text "a"))
                                                      (list "c2" "echo" '(:text "b"))))
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (register-echo ctx)
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (context-on ctx 'tools/post-execute
                  (lambda (exec result next)
                    (declare (ignore result))
                    (append (funcall next)
                            (list :additional-contexts
                                  (vector (user-text (format nil "ctx-~a"
                                                             (execution-call-id exec))
                                                     :plugin "p"))))))
      (agent-followup agent (user-text "go"))
      (let* ((types (event-types session))
             (first-result (position :tool/result types))
             (last-result (position :tool/result types :from-end t))
             (injected (plugin-messages session)))
        (is (not (null first-result)))
        (is (not (null last-result)))
        (is (/= first-result last-result))
        ;; Nothing was injected BETWEEN the two results, which is what keeps the
        ;; call/result adjacency intact.
        (is (not (member :user/message (subseq types (1+ first-result)
                                               last-result))))
        ;; Both contexts follow the last result, in model order.
        (let ((context-events
                (remove-if-not (lambda (event) (eq (event-type event) :user/message))
                               (coerce (session-events session 0 nil :decode nil) 'list))))
          (is (> (event-seq (car (last context-events)))
                 (event-seq (find :tool/result (session-events session 0 nil :decode nil)
                                  :key #'event-type :from-end t)))))
        (is (same '("ctx-c1" "ctx-c2") (message-texts injected)))))))

(test contexts-deferred-by-a-tool-body-follow-its-outer-result
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "composite"
                                                                   +empty-object+)
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (composite-tool ctx)
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "go"))
      (let* ((events (coerce (session-events session 0 nil :decode nil) 'list))
             (result-index (position :tool/result events :key #'event-type))
             (context-events (remove-if-not
                              (lambda (event)
                                (and (eq (event-type event) :user/message)
                                     (eq :plugin
                                         (getf (message-source (event-data event))
                                               :kind))))
                              events)))
        (is (not (null result-index)))
        (is (not (null context-events)))
        ;; The deferred contexts follow the outer result in the log, not precede it.
        (is (> (position (first context-events) events) result-index))
        (is (same '((:kind :plugin :plugin "a") (:kind :plugin :plugin "b"))
                  (mapcar (lambda (event) (message-source (event-data event)))
                          context-events)))))))

;;; ---------------------------------------------------------------------------
;;; The tools/pre-execute gate
;;; ---------------------------------------------------------------------------

(test a-pre-execute-denial-short-circuits-dispatch-into-an-error-result
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "danger"
                                                                   +empty-object+)
                                               (text-response "ok"))))
         (ctx (plugin-ctx))
         (ran (list nil)))
    (danger-tool ctx ran)
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (context-on ctx 'tools/pre-execute
                  (lambda (exec next)
                    (if (equal "danger" (execution-name exec))
                        (list :kind :deny :reason "blocked dangerous tool")
                        (funcall next))))
      (agent-followup agent (user-text "go"))
      (is (not (car ran)))
      (is (result-error-p session "c1"))
      (is (contains "blocked dangerous tool" (result-text session "c1"))))))

;;; ---------------------------------------------------------------------------
;;; Worked example: a native hook plugin is an ordinary plugin on the seams
;;; ---------------------------------------------------------------------------
;;; The taxonomy's whole point — no `dsh-hook-protocol', no external command, no
;;; `hook/*' log row: an ordinary plugin subscribing to the canonical events and
;;; answering typed decisions.

(defun native-guard (ctx config)
  "The original's `NativeGuard': four seams, four listeners, one fiber."
  (declare (ignore config))
  ;; 1. SessionStart: seed a standing instruction.
  (context-on ctx :agent/created
              (lambda (payload)
                (agent-inject (getf payload :agent)
                              (user-text (format nil "policy active (started: ~a)"
                                                 (source-text (getf payload :source)))
                                         :plugin "native-guard"))))
  ;; 2. PreStep: reject a forbidden prompt.
  (context-on ctx :agent/pre-step
              (lambda (payload next)
                (if (contains "rm -rf" (json-of (getf payload :messages)))
                    (list :kind :reject)
                    (funcall next))))
  ;; 3. PreToolUse: deny a dangerous tool by name.
  (context-on ctx 'tools/pre-execute
              (lambda (exec next)
                (if (equal "danger" (execution-name exec))
                    (list :kind :deny :reason "danger tool denied")
                    (funcall next))))
  ;; 4. PostToolUse: attach context after a tool ran.
  (context-on ctx 'tools/post-execute
              (lambda (exec result next)
                (declare (ignore exec result))
                (let ((decision (funcall next)))
                  (if (eq (getf decision :kind) :accept)
                      (plist-merge decision
                                   :additional-contexts
                                   (vector (user-text "audited"
                                                      :plugin "native-guard")))
                      decision)))))

(test a-native-guard-fires-all-four-seams-for-an-allowed-turn
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "echo" '(:text "hi"))
                                               (text-response "done"))))
         (ctx (plugin-ctx)))
    (load-plugin ctx #'native-guard)
    (register-echo ctx)
    (let* ((agent (plugin-agent ctx "a1" adapter))
           (session (agent-session agent)))
      (agent-followup agent (user-text "please echo hi"))
      ;; The session-start preamble was injected.
      (is (some (lambda (message)
                  (contains "policy active (started: startup)" (first-text message)))
                (plugin-messages session)))
      ;; The prompt was allowed, so a user-sourced message was recorded.
      (is (some (lambda (message) (eq :user (getf (message-source message) :kind)))
                (user-messages session)))
      ;; The tool ran, and post-execute attached its context.
      (is (some (lambda (event)
                  (and (eq :tool/result (event-type event))
                       (not (getf (aref (message-content (getf (event-data event) :message))
                                        0)
                                  :is-error))))
                (coerce (session-events session 0 nil :decode nil) 'list)))
      (is (some (lambda (message) (equal "audited" (first-text message)))
                (plugin-messages session)))
      ;; No `hook/*' events: a native plugin needs none.
      (is (null (hook-events session))))))

(test a-native-guard-blocks-a-destructive-prompt-inside-a-no-step-turn
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not run"))))
         (ctx (plugin-ctx)))
    (load-plugin ctx #'native-guard)
    (let ((agent (plugin-agent ctx "a2" adapter)))
      (agent-followup agent (user-text "run rm -rf /"))
      (is (null (served-requests adapter)))
      (is (same '((:kind :blocked)) (turn-end-reasons (agent-session agent)))))))

(test disposing-the-hook-plugins-fiber-removes-all-four-listeners
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (fiber (load-plugin ctx #'native-guard)))
    (fiber-dispose fiber)
    (let ((agent (plugin-agent ctx "a3" adapter)))
      ;; The prompt ran rather than being rejected, which proves the pre-step
      ;; listener went with the fiber.
      (agent-followup agent (user-text "run rm -rf /"))
      (is (= 1 (length (served-requests adapter))))
      (is (member :user/message (event-types (agent-session agent)))))))
