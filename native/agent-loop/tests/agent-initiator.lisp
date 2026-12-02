;;;; agent-initiator.lisp --- the ambient identity a driver's seams run under
;;;;
;;;; Port of `agent-initiator.spec.ts' (upstream 408 lines, 6 cases).  The subject
;;;; is the initiator boundary: one turn's explicit signal spans every seam it
;;;; reaches, a child's setup runs under its parent's boundary, and an agentless
;;;; direct tool call is ambient-free while a tool reached through a driver reads
;;;; the agent that started it.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Three cases need a driver parked at an awaited continuation
;;;;     "keeps overlapping driver continuations bound to their exact Agents' holds
;;;;     two drivers at one awaited continuation and reads each one's ambient
;;;;     identity across the suspension.  "drains the old driver before disabling
;;;;     ALS during agent-service restart" and "keeps ALS readable while root
;;;;     disposal drains sibling AgentLoop fibers" both act from outside the stack
;;;;     while a turn is parked in its stream.  This port's driver converges inside
;;;;     the call that woke it — `AGENT-FOLLOWUP' runs the whole turn before it
;;;;     answers — so there is no suspension point another actor could reach.  What
;;;;     the first case is about, a dispatched body reading the initiator its
;;;;     caller captured, is pinned by `tests/tool-calls.lisp' on the worker that
;;;;     runs it, and a nested driver reading its own exact agent is what case 3
;;;;     below pins.
;;;;
;;;;   `waitForIdle' has no counterpart
;;;;     `FOLLOWUP' drives its turn to convergence before it answers, so the await
;;;;     the original writes is already satisfied and the case reads the state
;;;;     directly.
;;;;
;;;;   `parentWhileChildDriverActive' is read at both points its claim needs
;;;;     The original reads it once, right after the child's handle exists.  A
;;;;     nested synchronous child driver cannot be sampled from the enclosing stack
;;;;     while it runs — what the ambient identity reads there is the child's, which
;;;;     the child's own body already pins — so this port reads the parent boundary
;;;;     where the original reads it AND again when the nested driver unwinds.
;;;;
;;;;   The test-only transport is a function, not a class with an async method
;;;;     `TestCapabilityTransport' materializes the ambient identity at its own
;;;;     request boundary.  A Common Lisp function is the whole of that: it reads
;;;;     the initiator through the registry it was built with, builds the headers,
;;;;     records the request, and answers the headers.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Reading a driven turn
;;; ---------------------------------------------------------------------------

(defun distinct-signals (signals)
  "How many distinct abort signals SIGNALS holds, compared by identity.

The original builds a `Set' and reads its size; a `Set' of objects compares by
identity, so this is the same count.  A seam that handed its listener no signal at
all leaves NIL in the list, which this counts as its own value rather than hiding."
  (length (remove-duplicates signals :test #'eq)))

(defun logged-call-arguments (session call-id)
  "The raw argument text SESSION's `tool/call' row for CALL-ID carries, or NIL."
  (loop for event across (session-events session 0 nil :decode nil)
        when (and (eq (event-type event) :tool/call)
                  (equal call-id (getf (event-data event) :call-id)))
          return (getf (event-data event) :arguments)))

(defun request-tool (adapter index name)
  "The tool schema NAME in the INDEXth request ADAPTER served, or NIL."
  (find name (getf (nth-request adapter index) :tools)
        :key (lambda (tool) (getf tool :name))
        :test #'equal))

;;; ---------------------------------------------------------------------------
;;; The test-only transport
;;; ---------------------------------------------------------------------------

(defstruct (capability-transport
            (:constructor make-capability-transport (agents requests)))
  "The original's test-only transport, which materializes ambient identity itself.

AGENTS is the registry the request boundary reads the initiator through, and
REQUESTS is the list every request is recorded onto, oldest first."
  (agents nil :read-only t)
  (requests nil))

(defun capability-transport-request (transport path)
  "Read the ambient identity at TRANSPORT's own request boundary and record it.

Answers the trusted header plist that identity produced, which is the point: the
caller states a path and the session id is filled in from the initiator the
transport itself reads, never from an argument the model could have supplied."
  (let ((headers (list "X-Harness-Session-Id"
                       (session-id (agent-session
                                    (agent-registry-require-initiator
                                     (capability-transport-agents transport)))))))
    (setf (capability-transport-requests transport)
          (append (capability-transport-requests transport)
                  (list (list :path path :headers headers))))
    headers))

;;; ---------------------------------------------------------------------------
;;; One explicit signal across a turn's seams
;;; ---------------------------------------------------------------------------

(test keeps-initiator-identity-minimal-while-one-explicit-signal-spans-each-turn-seam
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "observe-call" "observe"
                                                                   +empty-object+)
                                               (text-response "first done")
                                               (text-response "second done"))))
         (ctx (plugin-ctx))
         (registry (agent-registry-of ctx))
         (agent nil)
         (signals '())
         (pre-step-signals '())
         (pre-step-initiators '()))
    (context-on ctx :system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore assembly))
                  (when (eq agent (getf context :agent))
                    (push (getf context :signal) signals))
                  (funcall next)))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (when (eq agent (getf payload :agent))
                    ;; The boundary this turn established is the ambient identity
                    ;; at its own pre-step, and the step's own signal is explicit.
                    (push (agent-registry-current-initiator registry)
                          pre-step-initiators)
                    (push (getf payload :signal) pre-step-signals))
                  (funcall next)))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (when (eq agent (getf payload :agent))
                    (push (getf payload :signal) signals))
                  (funcall next)))
    (context-on ctx :agent/turn-stopping
                (lambda (payload)
                  (when (eq agent (getf payload :agent))
                    (push (getf payload :signal) signals))))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "observe"
             :description "observe explicit turn state"
             :parameters +empty-object+
             :execute (lambda (args exec)
                        (declare (ignore args))
                        ;; A tool body sees the turn's own explicit signal too.
                        (push (execution-signal exec) signals)
                        (vector (list :type :text :text "observed"))))))
    (setf agent (plugin-agent ctx "signal-owner" adapter))
    (agent-followup agent (user-text "first"))
    (let ((first-signal (car (last signals))))
      ;; The assemble, request, tool, and stopping seams all ran, and the two
      ;; model calls of this turn carried the same signal: one boundary, one
      ;; signal.  A seam that omitted its signal would leave NIL behind and the
      ;; identity count would then be two.
      (is (not (null first-signal)))
      (is (= 2 (length pre-step-signals)))
      (is (null (member nil signals)))
      (is (= 1 (distinct-signals
                (append signals
                        (list (getf (nth-request adapter 0) :signal)
                              (getf (nth-request adapter 1) :signal))))))
      (is (= 1 (distinct-signals (append pre-step-signals (list first-signal)))))
      (is (eq agent (first pre-step-initiators)))
      (is (= 1 (distinct-signals pre-step-initiators)))
      ;; The second turn opens a fresh boundary with its own signal, and the
      ;; former turn's is not reused.
      (setf signals '() pre-step-signals '() pre-step-initiators '())
      (agent-followup agent (user-text "second"))
      (let ((second-signal (car (last signals))))
        (is (not (null second-signal)))
        (is (null (member nil signals)))
        (is (= 1 (distinct-signals
                  (append signals
                          (list (getf (nth-request adapter 2) :signal))))))
        (is (eq second-signal (getf (nth-request adapter 2) :signal)))
        (is (= 1 (length pre-step-signals)))
        (is (eq second-signal (first pre-step-signals)))
        (is (not (eq second-signal first-signal)))
        ;; Both boundaries are unwound once the last turn converges.
        (is (null (agent-registry-current-initiator registry)))))))

;;; ---------------------------------------------------------------------------
;;; A child's setup under its parent's boundary
;;; ---------------------------------------------------------------------------

(test keeps-child-setup-under-the-parent-boundary-and-restores-the-parent
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "spawn" "spawn-child"
                                                                   +empty-object+)
                                               (tool-call-response "observe" "observe-child"
                                                                   +empty-object+)
                                               (text-response "child done")
                                               (text-response "parent done"))))
         (ctx (plugin-ctx))
         (registry (agent-registry-of ctx))
         (parent-during-setup nil)
         (explicit-child nil)
         (child-during-driver nil)
         (parent-while-child-driver-active nil)
         (parent-after-child-driver nil)
         (child nil))
    (llm-register-adapter ctx (list "mock") adapter)
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "spawn-child"
             :description "create one child agent"
             :parameters +empty-object+
             :execute
             (lambda (args exec)
               (declare (ignore args))
               (let ((parent (execution-agent exec)))
                 (unless parent (error "parent agent missing"))
                 (let* ((parent-ctx (agent-ctx parent))
                        (handle (agent-registry-create
                                 registry parent-ctx
                                 (list :session-id "child-session"
                                       :agent-options +mock-route+
                                       :parent-agent parent
                                       :setup
                                       (lambda (child-ctx child-agent)
                                         ;; Setup runs under the PARENT's boundary,
                                         ;; not the child's, even though it is handed
                                         ;; the child's own context.
                                         (setf parent-during-setup
                                               (agent-registry-require-initiator registry))
                                         (setf explicit-child child-agent)
                                         (tool-runtime-register
                                          (tools-of child-ctx) child-ctx
                                          (define-content-tool-fixture
                                            (list :name "observe-child"
                                                  :description "observe child execution identity"
                                                  :parameters +empty-object+
                                                  :execute
                                                  (lambda (args exec)
                                                    (declare (ignore args exec))
                                                    ;; The child's own driver
                                                    ;; established the child's
                                                    ;; boundary around this body.
                                                    (setf child-during-driver
                                                          (agent-registry-require-initiator
                                                           registry))
                                                    (vector (list :type :text
                                                                  :text "observed"))))))
                                         ;; Publication treats the setup's answer as a
                                         ;; commit thunk and calls it, so the handler
                                         ;; must not hand back the registration's own
                                         ;; disposer: that would delete the tool the
                                         ;; child's driver is about to call.
                                         nil)))))
                   (setf child (getf handle :agent))
                   (setf parent-while-child-driver-active
                         (agent-registry-require-initiator registry))
                   (agent-followup child (user-text "run child"))
                   ;; The nested driver has converged, so the parent's boundary is
                   ;; the ambient identity again.
                   (setf parent-after-child-driver
                         (agent-registry-require-initiator registry))
                   (funcall (getf handle :dispose))
                   (vector (list :type :text :text "child completed"))))))))
    (let* ((parent-handle (lifecycle-create ctx "parent-session"))
           (parent (agent-of parent-handle)))
      (agent-followup parent (user-text "spawn"))
      (is (eq parent parent-during-setup))
      (is (eq child explicit-child))
      (is (eq child child-during-driver))
      (is (eq parent parent-while-child-driver-active))
      (is (eq parent parent-after-child-driver))
      (is (null (agent-registry-current-initiator registry)))
      (dispose-handle parent-handle))))

;;; ---------------------------------------------------------------------------
;;; Agentless direct tools
;;; ---------------------------------------------------------------------------

(test keeps-agentless-direct-tools-ambient-free-and-builds-trusted-headers-internally
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "capability"
                                                                   "capability-request"
                                                                   (list "path" "/v1/capability"))
                                               (text-response "done"))))
         (ctx (plugin-ctx))
         (registry (agent-registry-of ctx))
         (transport (make-capability-transport registry '()))
         (signal (make-abort-signal))
         (direct-ambient nil)
         (captured nil))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "agentless-probe"
             :description "observe an agentless call"
             :parameters +empty-object+
             :execute (lambda (args exec)
                        (declare (ignore args exec))
                        (setf direct-ambient (agent-registry-current-initiator registry))
                        (vector (list :type :text :text "ok"))))))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
       (list :name "capability-request"
             :description "call the test capability transport"
             :parameters (list "path" (list "type" "string"))
             :execute (lambda (args exec)
                        (declare (ignore exec))
                        (setf captured (agent-registry-require-initiator registry))
                        (vector (list :type :text
                                      :text (json-of
                                             (capability-transport-request
                                              transport (field args "path")))))))))
    ;; A direct call belongs to no agent, so nothing is ambient while it runs.
    (let ((direct (tool-runtime-execute (tools-of ctx)
                                        (list :call-id "direct"
                                              :name "agentless-probe"
                                              :arguments +empty-object+
                                              :signal signal))))
      (is (null (getf direct :error)))
      (is (null direct-ambient)))
    (llm-register-adapter ctx (list "mock") adapter)
    (let* ((handle (lifecycle-create ctx "transport-session"))
           (agent (agent-of handle)))
      (agent-followup agent (user-text "call transport"))
      ;; The transport filled the session id in from the identity IT read, not
      ;; from anything the model's arguments carried.
      (is (same (list (list :path "/v1/capability"
                            :headers (list "X-Harness-Session-Id" "transport-session")))
                (capability-transport-requests transport)))
      ;; The schema the model was offered names no session or harness surface.
      (let ((parameters (string-downcase
                         (json-of (getf (request-tool adapter 0 "capability-request")
                                        :parameters)))))
        (is (null (search "session" parameters)))
        (is (null (search "harness" parameters))))
      (is (equal (json-of (list "path" "/v1/capability"))
                 (logged-call-arguments (agent-session agent) "capability")))
      (is (eq agent captured))
      (dispose-handle handle)
      (is (null (agent-registry-current-initiator registry))))))
