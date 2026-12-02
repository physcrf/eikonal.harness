;;;; approval.lisp --- the request path, the audit pair, and the policy fold
;;;;
;;;; One file for the original's two describes, because both exercise one service
;;;; and the fixtures they share already live in SUITE.

(in-package #:eikonal.harness.native.user-approval/tests)

(in-suite approval-suite)

(defun stored-session (ctx id)
  "A session created through CTX's store, so its log has an observer carrier.

A detached session publishes no `session/event': the observers are resolved from
the store attachment, which is what makes a post-commit observer failure
observable at all."
  (session-store-create (context-get ctx +sessions-service-name+) ctx id))

;;; ---------------------------------------------------------------------------
;;; ApprovalService.request
;;; ---------------------------------------------------------------------------

(test an-idle-ask-is-refused-before-anything-is-appended
  (let* ((ctx (mounted))
         (session (session-create "idle-ask"))
         (agent (agent-for session)))
    (is (signalled-with "outside an open turn"
                        (lambda ()
                          (approval-service-request (approval-of ctx) (request-of agent)))))
    (is (null (approval-events session)))))

(test a-closed-turn-does-not-satisfy-the-enclosure-precondition
  (let* ((ctx (mounted))
         (session (session-create "closed-turn"))
         (agent (agent-for session)))
    (session-append session :turn/start (list :turn 1))
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (is (signalled-with "outside an open turn"
                        (lambda ()
                          (approval-service-request (approval-of ctx) (request-of agent)))))
    (is (null (approval-events session)))))

(test fails-closed-to-unavailable-when-nobody-listens
  (let* ((ctx (mounted))
         (session (open-session "no-listeners"))
         (agent (agent-for session)))
    (let ((outcome (approval-service-request
                    (approval-of ctx)
                    (request-of agent :call-id "call-1" :reason "hook says ask"))))
      (is (eq :unavailable outcome))
      (is (equal '(:approval/asked :approval/decided)
                 (event-types (approval-events session))))
      (let ((asked (first (approval-events session)))
            (decided (second (approval-events session))))
        (is (equal "echo" (getf (event-data asked) :tool-name)))
        (is (equal "call-1" (getf (event-data asked) :call-id)))
        (is (equal "hook says ask" (getf (event-data asked) :reason)))
        (is (eq :unavailable (getf (event-data decided) :outcome)))
        (is (equal (getf (event-data asked) :id)
                   (getf (event-data decided) :id)))))))

(test omits-absent-optional-fields-from-the-asked-event
  (let* ((ctx (mounted))
         (session (open-session "optional-fields"))
         (agent (agent-for session)))
    (approval-service-request (approval-of ctx) (request-of agent))
    (let ((asked (first (approval-events session))))
      (is (equal '(:id :tool-name)
                 (sort (loop for (key nil) on (event-data asked) by #'cddr collect key)
                       #'string< :key #'symbol-name))))))

(test borrows-the-exact-request-for-scoped-dispatch-and-audit
  (let* ((ctx (mounted))
         (session (open-session "scoped-dispatch"))
         (agent (agent-for session))
         (scope nil)
         (received nil)
         (carrier nil))
    (let ((scope-fiber (context-inject ctx (list +approval-service-name+)
                                       (lambda (inner config)
                                         (declare (ignore config))
                                         (setf scope (create-scope inner agent))))))
      (context-on (scope-ctx scope) 'approval/request
                  (lambda (request next)
                    (declare (ignore next))
                    (setf received request
                          carrier (carrier-key-of host:*dispatch-context*))
                    :allowed-once))
      (let ((request (request-of agent :tool-name "scoped-tool"
                                       :call-id "scoped-call"
                                       :reason "scoped reason")))
        (is (eq :allowed-once (approval-service-request (approval-of ctx) request)))
        (is (eq agent carrier))
        (is (eq request received))
        (is (eql 2 (length (approval-events session))))
        (let ((asked (first (approval-events session)))
              (decided (second (approval-events session))))
          (is (equal "scoped-tool" (getf (event-data asked) :tool-name)))
          (is (equal "scoped-call" (getf (event-data asked) :call-id)))
          (is (equal "scoped reason" (getf (event-data asked) :reason)))
          (is (eq :allowed-once (getf (event-data decided) :outcome)))
          (is (equal (getf (event-data asked) :id)
                     (getf (event-data decided) :id)))))
      (fiber-dispose scope-fiber))))

(test contains-an-asked-observer-throw-after-append
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (mount-native-approval ctx)
    (let* ((session (stored-session ctx "asked-observer-throw"))
           (agent (agent-for session)))
      (session-append session :turn/start (list :turn 1))
      (capture-logger-warnings ctx)
      (context-on ctx 'session/event
                  (lambda (target event)
                    (declare (ignore target))
                    (when (eq :approval/asked (event-type event))
                      (error "observer failed after asked append"))))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore request next))
                    :allowed-once))
      (is (eq :allowed-once (approval-service-request (approval-of ctx)
                                                      (request-of agent))))
      (is (equal '(:approval/asked :approval/decided)
                 (event-types (approval-events session))))
      (is (equal (getf (event-data (first (approval-events session))) :id)
                 (getf (event-data (second (approval-events session))) :id)))
      (is (warned-about
           "session/event listener threw: observer failed after asked append")))))

(test contains-a-decided-observer-throw-after-append
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (mount-native-approval ctx)
    (let* ((session (stored-session ctx "decided-observer-throw"))
           (agent (agent-for session)))
      (session-append session :turn/start (list :turn 1))
      (capture-logger-warnings ctx)
      (context-on ctx 'session/event
                  (lambda (target event)
                    (declare (ignore target))
                    (when (eq :approval/decided (event-type event))
                      (error "observer failed after decided append"))))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore request next))
                    :rejected))
      (is (eq :rejected (approval-service-request (approval-of ctx)
                                                  (request-of agent))))
      (is (equal '(:approval/asked :approval/decided)
                 (event-types (approval-events session))))
      (let ((asked (first (approval-events session)))
            (decided (second (approval-events session))))
        (is (equal (getf (event-data asked) :id)
                   (getf (event-data decided) :id)))
        (is (eq :rejected (getf (event-data decided) :outcome))))
      (is (warned-about
           "session/event listener threw: observer failed after decided append")))))

(test propagates-an-append-failure-that-prevented-log-growth
  ;; The original hands its fake session an `append' that throws.  A real log is
  ;; written through SESSION-APPEND, so what makes the append fail here is a
  ;; payload it refuses to snapshot — and the pair must stay unwritten.
  (let* ((ctx (mounted))
         (session (open-session "append-failure"))
         (agent (agent-for session)))
    (is (signalled-with "non-JSON-serializable"
                        (lambda ()
                          (approval-service-request (approval-of ctx)
                                                    (request-of agent :call-id (lambda () nil))))))
    (is (null (approval-events session)))))

(test returns-the-first-answering-listener-outcome
  (let* ((ctx (mounted))
         (session (open-session "first-answer"))
         (agent (agent-for session))
         (second-ran nil))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :allowed-once))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (setf second-ran t)
                  :rejected))
    (is (eq :allowed-once (approval-service-request (approval-of ctx)
                                                    (request-of agent))))
    (is (not second-ran))))

(test a-non-owning-listener-delegates-to-the-fail-closed-default
  (let* ((ctx (mounted))
         (session (open-session "delegate"))
         (agent (agent-for session)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request))
                  (funcall next)))
    (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                   (request-of agent))))))

(test dispatches-to-global-and-matching-agent-scoped-listeners
  (let* ((ctx (mounted))
         (agent-a (agent-for (open-session "scope-a")))
         (agent-b (agent-for (open-session "scope-b")))
         (scope-a nil)
         (scope-b nil)
         (heard '()))
    (let ((scopes-fiber (context-inject ctx (list +approval-service-name+)
                                        (lambda (inner config)
                                          (declare (ignore config))
                                          (setf scope-a (create-scope inner agent-a)
                                                scope-b (create-scope inner agent-b))))))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (push (if (eq agent-a (getf request :agent)) "global:A" "global:B")
                          heard)
                    (funcall next)))
      (context-on (scope-ctx scope-a) 'approval/request
                  (lambda (request next)
                    (declare (ignore request))
                    (push "scoped:A" heard)
                    (funcall next)))
      (context-on (scope-ctx scope-b) 'approval/request
                  (lambda (request next)
                    (declare (ignore request))
                    (push "scoped:B" heard)
                    (funcall next)))
      (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                     (request-of agent-a))))
      (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                     (request-of agent-b))))
      (is (equal '("global:A" "scoped:A" "global:B" "scoped:B") (nreverse heard)))
      (fiber-dispose scopes-fiber))))

(test keys-the-scoped-dispatch-carrier-to-the-exact-request-agent
  (let* ((ctx (mounted))
         (agent (agent-for (open-session "carrier-key")))
         (scope nil)
         (seen-key nil)
         (seen-agent nil))
    (let ((scope-fiber (context-inject ctx (list +approval-service-name+)
                                       (lambda (inner config)
                                         (declare (ignore config))
                                         (setf scope (create-scope inner agent))))))
      (context-on (scope-ctx scope) 'approval/request
                  (lambda (request next)
                    (setf seen-key (carrier-key-of host:*dispatch-context*)
                          seen-agent (getf request :agent))
                    (funcall next)))
      (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                     (request-of agent))))
      (is (eq agent seen-key))
      (is (eq agent seen-agent))
      (fiber-dispose scope-fiber))))

(test contains-a-throwing-answerer-as-unavailable
  (let* ((ctx (mounted))
         (session (open-session "throwing-answerer"))
         (agent (agent-for session)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (error "transport died")))
    (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                   (request-of agent))))
    (is (eq :unavailable (getf (event-data (second (approval-events session)))
                               :outcome)))))

(test normalizes-a-rogue-non-vocabulary-answer-to-unavailable
  (let* ((ctx (mounted))
         (session (open-session "rogue-answer"))
         (agent (agent-for session)))
    ;; A caller's answerer can return anything; the seam must not leak it into
    ;; callers' closed-union switches.
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :yolo))
    (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                   (request-of agent))))))

(test an-already-aborted-signal-settles-cancelled-without-asking-anyone
  (let* ((ctx (mounted))
         (session (open-session "pre-aborted"))
         (agent (agent-for session))
         (signal (make-abort-signal))
         (asked nil))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (setf asked t)
                  :allowed-once))
    (abort-signal-abort signal)
    (is (eq :cancelled (approval-service-request (approval-of ctx)
                                                 (request-of agent :signal signal))))
    (is (not asked))
    (is (equal '(:approval/asked :approval/decided)
               (event-types (approval-events session))))
    (is (eq :cancelled (getf (event-data (second (approval-events session))) :outcome)))))

(test an-abort-during-the-question-wins-over-the-answer
  ;; The original leaves the answerer pending and aborts from outside, so the
  ;; late answer is discarded.  A synchronous dispatch completes inside the call,
  ;; so the abort lands during it — and the same rule decides the race.
  (let* ((ctx (mounted))
         (session (open-session "mid-abort"))
         (agent (agent-for session))
         (signal (make-abort-signal)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (abort-signal-abort signal)
                  :allowed-once))
    (is (eq :cancelled (approval-service-request (approval-of ctx)
                                                 (request-of agent :signal signal))))
    (is (eql 1 (count :approval/decided (event-types (approval-events session))
                      :test #'eq)))
    (is (eq :cancelled (getf (event-data (second (approval-events session))) :outcome)))))

(test a-late-rejection-after-abort-is-discarded
  (let* ((ctx (mounted))
         (session (open-session "late-rejection"))
         (agent (agent-for session))
         (signal (make-abort-signal)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (abort-signal-abort signal)
                  (error "answered too late")))
    (is (eq :cancelled (approval-service-request (approval-of ctx)
                                                 (request-of agent :signal signal))))
    (is (eq :cancelled (getf (event-data (second (approval-events session))) :outcome)))))

(test resolves-the-answer-when-the-signal-never-aborts
  (let* ((ctx (mounted))
         (session (open-session "unaborted"))
         (agent (agent-for session))
         (signal (make-abort-signal)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :rejected))
    (is (eq :rejected (approval-service-request (approval-of ctx)
                                                (request-of agent :signal signal))))))

(test issues-a-fresh-id-per-request
  (let* ((ctx (mounted))
         (session (open-session "fresh-ids"))
         (agent (agent-for session)))
    (approval-service-request (approval-of ctx) (request-of agent))
    (approval-service-request (approval-of ctx) (request-of agent))
    (let ((ids (loop for event in (approval-events session)
                     when (eq :approval/asked (event-type event))
                       collect (getf (event-data event) :id))))
      (is (eql 2 (length ids)))
      (is (not (equal (first ids) (second ids)))))))

(test drops-a-disposed-plugin-listener-from-the-chain
  (let* ((ctx (mounted))
         (agent (agent-for (open-session "hmr-listener"))))
    (let ((fiber (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner config)
                                   (declare (ignore config))
                                   (context-on inner 'approval/request
                                               (lambda (request next)
                                                 (declare (ignore request next))
                                                 :allowed-once))))))
      (is (eq :allowed-once (approval-service-request (approval-of ctx)
                                                      (request-of agent))))
      (fiber-dispose fiber)
      (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                     (request-of agent)))))))

;;; ---------------------------------------------------------------------------
;;; approval policy (the approval/policy fold)
;;; ---------------------------------------------------------------------------
;;; The original's second describe re-declares both sentences locally rather than
;;; importing them, and this port does the same: neither is part of the module's
;;; surface, so a case that reads one spells it out.

(defparameter +never-sentence+
  (concatenate 'string
               "Approval prompts are disabled in this session: actions that "
               "require approval are rejected automatically — do not request "
               "sandbox escalation (do not set `sandbox_permissions`).")
  "The model-facing statement for the deterministic `never' policy.")

(defparameter +ask-sentence+
  (concatenate 'string
               "Approval policy: ask. Operations that require approval may ask "
               "through the configured answerers; without an available answerer, "
               "the request fails closed.")
  "The model-facing statement for an interactive policy that may still fail closed.")

(test folds-to-the-last-policy-event
  (let* ((ctx (make-context))
         (service (mount-native-approval ctx))
         (session (open-session "sess-fold")))
    (is (null (approval-service-override-of service session)))
    (set-approval-policy session :never)
    (set-approval-policy session :ask)
    (is (eq :ask (approval-service-override-of service session)))
    (is (eq :approval/policy (event-type (last-event session))))
    (is (eq :ask (getf (event-data (last-event session)) :policy)))))

(test rejects-a-policy-outside-the-closed-vocabulary-before-appending
  (let ((session (session-create "policy-vocabulary")))
    (is (signalled-with "approval policy must be one of \"ask\" or \"never\""
                        (lambda () (set-approval-policy session :sometimes))))
    (is (null (approval-events session)))))

(test defaults-a-schemaless-construction-to-ask
  ;; A NIL configuration bypasses the schema default, which is the precedent for
  ;; covering a defaulted Config member's type-narrowing fallback.  The mount
  ;; still activates the service's unit, because the native registration lives in
  ;; ACTIVATE rather than in construction.
  (let* ((ctx (make-context))
         (service (mount-native-approval ctx nil))
         (agent (agent-for (open-session "sess-bare-config"))))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :allowed-once))
    (is (eq :allowed-once (approval-service-request service (request-of agent))))))

(test contains-a-synchronously-throwing-answerer-as-unavailable
  (let* ((ctx (mounted))
         (agent (agent-for (open-session "sess-syncthrow"))))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  (error "sync bug")))
    (is (eq :unavailable (approval-service-request (approval-of ctx)
                                                   (request-of agent))))))

(test a-never-config-rejects-without-consulting-any-answerer
  (let ((ctx (make-context)))
    (mount-native-approval ctx (list :policy :never))
    (let ((consulted nil)
          (session (open-session "sess-gate-1")))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore request))
                    (setf consulted t)
                    (funcall next)))
      (is (eq :rejected (approval-service-request
                         (approval-of ctx)
                         (request-of (agent-for session) :tool-name "bash"))))
      (is (not consulted))
      ;; The audit pair still lands on the session log.
      (is (eql 1 (count :approval/asked (event-types (approval-events session))
                        :test #'eq)))
      (is (eql 1 (count :approval/decided (event-types (approval-events session))
                        :test #'eq))))))

(test the-gate-decides-first-against-an-answerer-registered-before-the-service
  (let ((ctx (make-context)))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :allowed-once))
    (mount-native-approval ctx (list :policy :never))
    (let ((agent (agent-for (open-session "sess-gate-2"))))
      (is (eq :rejected (approval-service-request (approval-of ctx)
                                                  (request-of agent :tool-name "bash")))))))

(test never-is-unbypassable-by-an-answerer-prepended-after-the-service
  ;; Cordis prepend unshifts ahead of every existing listener, including any gate
  ;; LISTENER the service could register — which is exactly why the `never'
  ;; decision lives inside the request path instead.  This eager grant would
  ;; bypass a listener-based gate and therefore must never run.
  (let ((ctx (make-context)))
    (mount-native-approval ctx (list :policy :never))
    (let ((consulted nil)
          (session (open-session "sess-gate-3")))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore request next))
                    (setf consulted t)
                    :allowed-once)
                  :prepend t)
      (is (eq :rejected (approval-service-request
                         (approval-of ctx) (request-of (agent-for session)))))
      (is (not consulted))
      (is (equal '(:approval/asked :approval/decided)
                 (event-types (approval-events session)))))))

(test a-session-override-outranks-the-configured-default-in-both-directions
  (let ((ctx (make-context)))
    (mount-native-approval ctx (list :policy :never))
    (context-on ctx 'approval/request
                (lambda (request next)
                  (declare (ignore request next))
                  :allowed-once))
    (let ((service (approval-of ctx))
          (session (open-session "sess-gate-4")))
      (is (null (approval-service-override-of service session)))
      (set-approval-policy session :ask)
      (is (eq :ask (approval-service-override-of service session)))
      (is (eq :allowed-once (approval-service-request
                             service (request-of (agent-for session) :tool-name "bash"))))
      (set-approval-policy session :never)
      (is (eq :rejected (approval-service-request
                         service (request-of (agent-for session) :tool-name "bash")))))))

(test queues-a-live-policy-switch-for-the-next-model-step
  (let* ((ctx (mounted))
         (service (approval-of ctx))
         (session (open-session "sess-policy-notice"))
         (agent (agent-for session 'recording-agent)))
    (approval-service-set-policy service agent :never)
    (approval-service-set-policy service agent :never)
    (is (eq :never (approval-service-override-of service session)))
    (is (eql 1 (length (recording-agent-injected agent))))
    (let* ((message (first (recording-agent-injected agent)))
           (blocks (message-content message)))
      (is (eql 1 (length blocks)))
      (is (eq :text (getf (aref blocks 0) :type)))
      (is (equal "The approval policy changed from \"ask\" to \"never\" (changed by the user)."
                 (getf (aref blocks 0) :text)))
      (is (eq :user-approval (getf (message-source message) :kind))))))

(test contributes-the-complete-current-policy-as-cache-safe-context
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (mount-native-approval ctx)
    (let* ((ask-agent (agent-for (open-session "sess-sect-ask")))
           (never-session (open-session "sess-sect-never"))
           (never-agent (agent-for never-session)))
      (set-approval-policy never-session :never)
      (is (equal +ask-sentence+ (policy-context ctx (list :agent ask-agent))))
      (is (equal +never-sentence+ (policy-context ctx (list :agent never-agent))))
      ;; A bare assembly (no agent) has no session to state.
      (is (equal "" (policy-context ctx (list)))))))

(test reflects-the-latest-durable-switch-and-stays-byte-stable
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (mount-native-approval ctx)
    (let* ((session (open-session "sess-context-switch"))
           (agent (agent-for session)))
      (is (equal +ask-sentence+ (policy-context ctx (list :agent agent))))
      (is (equal +ask-sentence+ (policy-context ctx (list :agent agent))))
      (set-approval-policy session :never)
      (set-approval-policy session :ask)
      (set-approval-policy session :never)
      (is (equal +never-sentence+ (policy-context ctx (list :agent agent))))
      (is (equal +never-sentence+ (policy-context ctx (list :agent agent)))))))

(test disposes-the-runtime-context-contribution-with-the-service
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (multiple-value-bind (service fiber) (mount-native-approval ctx)
      (declare (ignore service))
      (let ((agent (agent-for (open-session "sess-hmr-service-live"))))
        (is (not (null (policy-entry ctx (list :agent agent)))))
        (fiber-dispose fiber)
        (is (null (policy-entry ctx (list :agent agent))))))))
