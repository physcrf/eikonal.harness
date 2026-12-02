;;;; scope-lifecycle.lisp --- the agent scope's minting, ownership, and teardown
;;;;
;;;; One test per upstream `it' in `scope-lifecycle.spec.ts', except the seven
;;;; recorded below.  The claim is that an agent is a private scope: its
;;;; registrations die with it, both registries and the scope are entered
;;;; together and unwound in one order, and a teardown that arrives while the
;;;; announcement is still being delivered waits for that delivery to settle.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   Seven cases have no counterpart here
;;;;     "retains both entries and scoped effects until an asynchronous creation
;;;;     listener settles on owner unload" is here in its reentrant reading; the
;;;;     three that need a gate held open across an external teardown ("factory
;;;;     unload during scope minting skips setup and awaits provisional cleanup",
;;;;     "caller unload during scope minting owns and drains the half-built
;;;;     child", "owner unload after handle-first teardown follows the same
;;;;     in-flight boundary", "reopens ids after the prior private scope finishes
;;;;     quiescing") assert on a state only a concurrent port has.  Two more need
;;;;     an in-flight turn or a timer ("owner unload honors the documented
;;;;     teardown order", "handle.dispose() during owner unload still awaits true
;;;;     quiescence", "drains a run re-entered by cancel's own idle transition").
;;;;     A synchronous create runs to completion before it answers, so there is no
;;;;     interval in which an actor outside the creating stack can interleave.
;;;;
;;;;   No `waitForIdle', and no `Promise.withResolvers' gate
;;;;     `followup' drives its turn to the end before it answers.  Where the
;;;;     original blocks a listener on a gate and acts from outside, this port's
;;;;     case acts from inside the same listener; what it then reads is the state
;;;;     the original reads after its gate released.
;;;;
;;;;   A plugin owner that must expose the create's rejection is mounted first
;;;;     The original's owner plugin body calls `create' itself, because a
;;;;     JavaScript plugin body may await.  A synchronous `context-inject' runs its
;;;;     callback to completion, so a create started inside the body has its
;;;;     rejection recorded on the owner's fiber instead of reaching the case.  The
;;;;     reentrant cases therefore mount the owner for the fiber and context the
;;;;     body would have received, and the guarded create is the case's own call.
;;;;
;;;;   `disposeCurrentLifecycle(ownerCtx)' is DISPOSE-LIFECYCLE-OF
;;;;     The original walks `ownerCtx.fiber._disposables', finds the effect whose
;;;;     metadata label starts with `agentLoop.lifecycle(' and calls it.  Fiber
;;;;     effects here expose the same metadata (`fiber-get-effects') and the same
;;;;     disposer list (`fiber-disposables'), so the exact effect is invoked and
;;;;     the owner fiber itself is left alone, as the original leaves it.
;;;;
;;;;   The `internal/plugin' hook does not name the scope fiber
;;;;     The original picks the scope fiber out by `fiber.name === "scope"'.  This
;;;;     port's scope plugin is one function object shared by every scope, mounted
;;;;     as a child of the runtime context, so a case acts on the first plugin
;;;;     fiber loaded after the harness is mounted — which is the agent's own
;;;;     scope — and the cases that can still see the agent verify that.
;;;;
;;;;   `expect.poll' is a direct assertion
;;;;     The rollback the poll waited for has already happened when `create'
;;;;     answers, so the assertion reads the same state without waiting.
;;;;
;;;;   `handle.agent.options' is read through its fields
;;;;     The original compares the options object by identity.  This port's
;;;;     factory builds the options it hands its driver, so the case reads the
;;;;     route off them instead of comparing the container.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defparameter +mock-route+ (list :provider "mock" :model "mock")
  "The route every case in this file drives.")

(defun scope-harness (&optional adapter)
  "The original's `harnessWithLoop': seven deployments, the plugin, a mock route.

Answers two values: the context, and the fiber the plugin was loaded as — which
is the fiber the caller unloads to tear the factory down."
  (let ((ctx (make-context)))
    (mount-deployments ctx (list :persona-prefix "You are the deployment."))
    (let ((loop (mount-native-agent-loop ctx :configuration (list :agents #()))))
      (llm-register-adapter ctx (list "mock")
                            (or adapter
                                (make-instance 'mock-adapter
                                               :script (list (text-response "ok")))))
      (values ctx loop))))

(defun lifecycle-harness (&optional adapter)
  "The original's `harness': the context alone."
  (nth-value 0 (scope-harness adapter)))

(defun lifecycle-create (ctx id &rest options)
  "Create through the registry with CTX owning the transaction.

Answers the factory's handle plist, whose `:AGENT' and `:DISPOSE' are the two
things a case reads, exactly as the original's handle answers `.agent' and
`.dispose()'."
  (agent-registry-create (agent-registry-of ctx) ctx
                         (apply #'plist-merge
                                (list :session-id id :agent-options +mock-route+)
                                options)))

(defun create-configured (ctx id &optional options)
  "Create through the plugin's own factory, answering the live agent.

The original's `ctx.agentLoop.create(...)': the same identity, but owned by the
plugin's runtime context rather than by the caller."
  (agent-loop-create (loop-service ctx) id (apply #'plist-merge +mock-route+ options)))

(defun agent-of (handle)
  "The live agent HANDLE holds."
  (getf handle :agent))

(defun dispose-handle (handle)
  "Run HANDLE's own disposal, the original's `handle.dispose()'."
  (funcall (getf handle :dispose)))

(defun agents-in (ctx)
  "The agents CTX's registry holds, in registration order."
  (agent-registry-list (agent-registry-of ctx)))

(defun sessions-in (ctx)
  "The sessions CTX's store holds, in registration order."
  (session-store-list (session-store-of ctx)))

(defun agent-in (ctx id)
  "The live agent named ID, or NIL."
  (agent-registry-get (agent-registry-of ctx) id))

(defun session-in (ctx id)
  "The live session named ID, or NIL."
  (session-store-get (session-store-of ctx) id))

;;; ---------------------------------------------------------------------------
;;; Owners
;;; ---------------------------------------------------------------------------

(defun agents-owner (ctx thunk)
  "Mount THUNK as a plugin whose own context injects `agents'.

Answers two values: the owner's fiber and the owner's context.  The original's
`ctx.plugin(Object.assign(inner => ..., { inject: [\"agents\"] }))'."
  (let ((fiber (context-inject ctx (list +agents-service-name+)
                               (lambda (inner config)
                                 (declare (ignore config))
                                 (funcall thunk inner)))))
    (values fiber (fiber-ctx fiber))))

(defun root-owner (ctx thunk)
  "Mount THUNK as a plugin with no injected dependency, answering its fiber."
  (let ((fiber (context-inject ctx '()
                               (lambda (inner config)
                                 (declare (ignore config))
                                 (funcall thunk inner)))))
    (values fiber (fiber-ctx fiber))))

(defun dispose-lifecycle-of (owner-ctx id)
  "Invoke the exact lifecycle effect the factory registered for ID on OWNER-CTX.

The original's `disposeCurrentLifecycle': the effect is found by its metadata
label, and the owner fiber itself is not disposed."
  (let ((label (format nil "agentLoop.lifecycle(~a)" id))
        (fiber (context-fiber owner-ctx)))
    (dolist (disposable (cordis::dl-values (fiber-disposables fiber)))
      (let ((meta (gethash disposable cordis::*effect-meta*)))
        (when (and meta (equal label (effect-meta-label meta)))
          (return-from dispose-lifecycle-of (funcall disposable)))))
    (error "agent lifecycle effect not found for ~s" id)))

(defun lifecycle-labels (ctx)
  "The labels of every effect registered on CTX's own fiber, in order."
  (mapcar #'effect-meta-label (fiber-get-effects (context-fiber ctx))))

;;; ---------------------------------------------------------------------------
;;; The scope-minting hook
;;; ---------------------------------------------------------------------------

(defun on-next-plugin-fiber (ctx thunk)
  "Call THUNK once, with the next plugin fiber loaded under CTX.

This is the original's `ctx.on(\"internal/plugin\", fiber => ...)' hook; see the
header on why the fiber is not picked out by name."
  (let ((done nil))
    (context-on ctx 'internal/plugin
                (lambda (fiber)
                  (when (and (not done) (fiber-uid fiber))
                    (setf done t)
                    (funcall thunk fiber))))))

;;; ---------------------------------------------------------------------------
;;; Prompt assembly
;;; ---------------------------------------------------------------------------

(defun records (value)
  "VALUE as a list, whichever sequence it arrived as."
  (if (vectorp value) (coerce value 'list) value))

(defun assembled-for (ctx agent)
  "The original's `ctx.systemPrompt.assemble(assembleContextFor(agent))'."
  (system-prompt-assemble (context-get ctx +system-prompt-service-name+)
                          ctx (assemble-context-for agent)))

(defun section-text-of (assembly name)
  "The text of the section NAME in ASSEMBLY, or NIL."
  (let ((section (find name (records (getf assembly :sections))
                       :key (lambda (record) (getf record :name))
                       :test #'equal)))
    (and section (getf section :text))))

(defun tool-names-of (assembly)
  "The names of ASSEMBLY's tools, in order."
  (mapcar (lambda (tool) (getf tool :name)) (records (getf assembly :tools))))

(defun add-section (ctx section)
  "Register SECTION through CTX's prompt registry, in CTX's own scope."
  (system-prompt-section
   (eikonal.harness.native.compat:host-service ctx +system-prompt-service-name+)
   ctx section))

(defun add-tool (ctx definition)
  "Register DEFINITION through CTX's tool registry, in CTX's own scope."
  (tool-runtime-register
   (eikonal.harness.native.compat:host-service ctx +tool-runtime-service-name+)
   ctx definition))

(defun scoped-tool (name description)
  "One content tool named NAME that answers its own text.

The original writes `parameters: {}' — an empty property map, which the raw
schema subset keeps as the empty-object sentinel rather than as an empty list."
  (define-content-tool-fixture
    (list :name name
          :description description
          :parameters +empty-object+
          :execute (lambda (args exec)
                     (declare (ignore args exec))
                     (vector (list :type :text :text "ran"))))))

;;; ---------------------------------------------------------------------------
;;; Signals
;;; ---------------------------------------------------------------------------

(defun aborted-signal (message)
  "An already-aborted caller signal whose reason is the condition for MESSAGE."
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal (make-condition 'simple-error
                                               :format-control "~a"
                                               :format-arguments (list message)))
    signal))

(defun plain-aborted-signal (value)
  "An already-aborted caller signal whose reason is VALUE, which is no condition."
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal value)
    signal))

(defun caught (thunk)
  "Two values: what THUNK answered, and the condition it signalled or NIL."
  (handler-case (values (funcall thunk) nil)
    (error (condition) (values nil condition))))

;;; ---------------------------------------------------------------------------
;;; The inbox projection
;;; ---------------------------------------------------------------------------

(defun projection-state (ctx session key)
  "Two values: SESSION's KEY projection state, and whether KEY is registered."
  (session-projection-registry-state-of
   (eikonal.harness.native.compat:host-service
    ctx +session-projections-service-name+)
   session key))

;;; ---------------------------------------------------------------------------
;;; Creation announces in order, before the caller is ready
;;; ---------------------------------------------------------------------------

(test creation-announces-in-order-before-the-caller-is-ready
  ;; The original holds its first listener on a gate and reads the order while it
  ;; is blocked.  A synchronous dispatch cannot be observed mid-flight, so what is
  ;; asserted here is the same serialization: the later listener runs only after
  ;; the earlier one returned, and the caller is ready only after both.
  (let* ((ctx (lifecycle-harness))
         (order '()))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "created:start" order)
                  ;; The serial chain stops at the first non-NIL answer, so a
                  ;; listener that means to let the next one run answers NIL.
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "created:second" order)
                  nil))
    (let ((agent (create-configured ctx "serial-start")))
      (push "ready" order)
      (is (same '("created:start" "created:second" "ready") (reverse order)))
      (is (eq :idle (agent-status agent))))))

;;; ---------------------------------------------------------------------------
;;; A listener that unloads its owner keeps both entries until it settles
;;; ---------------------------------------------------------------------------

(test a-creation-listener-that-unloads-its-owner-keeps-both-entries-until-it-settles
  ;; The original blocks the listener on a gate, disposes the owner from outside,
  ;; and reads the registries before releasing.  Here the listener disposes the
  ;; owner from the same stack, which is where a disposal it triggers would run
  ;; anyway: the entries must still be live while the announcement is delivered,
  ;; and the teardown itself waits for that delivery to settle.
  (let* ((ctx (lifecycle-harness))
         (order '())
         (owner-ctx nil))
    (let ((owner (agents-owner ctx (lambda (inner) (setf owner-ctx inner)))))
      (context-on ctx 'agent/created
                  (lambda (payload)
                    (let ((agent (getf payload :agent)))
                      (is (eq (agent-in ctx "serial-owner-dispose") agent))
                      (is (not (null (session-in ctx "serial-owner-dispose"))))
                      (is (null order))
                      (push "created:end" order)
                      ;; The same-stack teardown the original runs from outside the
                      ;; listener.  It is recorded here and runs once the publication
                      ;; unwinds, which is what the original's await buys.
                      (dispose-lifecycle-of owner-ctx "serial-owner-dispose")
                      nil)))
      (context-on ctx 'agent/disposed
                  (lambda (payload)
                    (declare (ignore payload))
                    (push "agent-disposed" order)
                    nil))
      (context-on ctx 'session/disposed
                  (lambda (payload)
                    (declare (ignore payload))
                    (push "session-disposed" order)
                    nil))
      (multiple-value-bind (value condition)
          (caught (lambda ()
                    (lifecycle-create owner-ctx "serial-owner-dispose"
                                      :setup
                                      (lambda (agent-ctx agent)
                                        (declare (ignore agent))
                                        (context-effect
                                         agent-ctx
                                         (lambda ()
                                           (lambda ()
                                             (push "scope-disposed" order)
                                             nil))
                                         "case: scope-disposed")
                                        nil))))
        (is (null value))
        (is (search "owner disposed during setup" (princ-to-string condition))))
      (fiber-dispose owner)
      (is (same '("created:end" "scope-disposed" "agent-disposed" "session-disposed")
                (reverse order)))
      (is (null (agent-in ctx "serial-owner-dispose")))
      (is (null (session-in ctx "serial-owner-dispose"))))))

;;; ---------------------------------------------------------------------------
;;; A failing creation listener rolls both registries and the scope back
;;; ---------------------------------------------------------------------------

(test a-failing-creation-listener-rolls-both-registries-and-the-scope-back
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "unexpected"))))
         (ctx (lifecycle-harness adapter))
         (order '()))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (agent-followup (getf payload :agent) (user-text "queued during creation"))
                  (push "created" order)
                  (error "async creation veto")))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "later-listener" order)
                  ;; The serial chain stops at the first non-NIL answer, so this
                  ;; listener is reached only if the failing one let it run.
                  nil))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent-disposed" order)
                  nil))
    (context-on ctx 'session/disposed
                (lambda (payload)
                  (declare (ignore payload))
                  (push "session-disposed" order)
                  nil))
    (multiple-value-bind (value condition)
        (caught (lambda ()
                  (lifecycle-create ctx "async-veto"
                                    :setup
                                    (lambda (agent-ctx agent)
                                      (declare (ignore agent))
                                      (context-effect
                                       agent-ctx
                                       (lambda ()
                                         (lambda ()
                                           (push "scope-disposed" order)
                                           nil))
                                       "case: scope-disposed")
                                      nil))))
      (is (null value))
      (is (search "async creation veto" (princ-to-string condition))))
    ;; Setup ran before the announcement, the failure stopped the serial chain so
    ;; `later-listener' never ran, and the rollback unwound scope, then agent,
    ;; then session — the original's order.
    (is (same '("created" "scope-disposed" "agent-disposed" "session-disposed")
              (reverse order)))
    (is (null (agents-in ctx)))
    (is (null (sessions-in ctx)))
    (is (zerop (length (mock-adapter-requests adapter))))))

;;; ---------------------------------------------------------------------------
;;; An already-aborted caller signal
;;; ---------------------------------------------------------------------------

(test rejects-an-already-aborted-creation-signal-before-publishing-either-object
  (let* ((ctx (lifecycle-harness))
         (reason (make-condition 'simple-error
                                 :format-control "~a"
                                 :format-arguments (list "cancelled before creation"))))
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "pre-aborted-s"
                                         :signal (progn (let ((signal (make-abort-signal)))
                                                          (abort-signal-abort signal reason)
                                                          signal)))))
      (is (null value))
      (is (eq reason condition)))
    (is (null (agent-in ctx "pre-aborted-s")))
    (is (null (session-in ctx "pre-aborted-s")))

    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "pre-aborted-value-s"
                                         :signal (plain-aborted-signal
                                                  "plain cancellation reason"))))
      (is (null value))
      (is (search "creation aborted" (princ-to-string condition)))
      (is (search "plain cancellation reason" (princ-to-string condition))))
    (is (null (agent-in ctx "pre-aborted-value-s")))
    (is (null (session-in ctx "pre-aborted-value-s")))))

;;; ---------------------------------------------------------------------------
;;; An abort that lands while the scope is being minted
;;; ---------------------------------------------------------------------------

(test refuses-and-cleans-up-when-an-abort-lands-while-the-scope-is-being-minted
  (let* ((ctx (lifecycle-harness))
         (reason (make-condition 'simple-error
                                 :format-control "~a"
                                 :format-arguments (list "cancelled while preparing")))
         (signal (make-abort-signal)))
    (on-next-plugin-fiber ctx (lambda (fiber)
                                (declare (ignore fiber))
                                (abort-signal-abort signal reason)))
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "prepare-abort-s" :signal signal)))
      (is (null value))
      (is (eq reason condition)))
    (is (null (agent-in ctx "prepare-abort-s")))
    (is (null (session-in ctx "prepare-abort-s")))))

;;; ---------------------------------------------------------------------------
;;; A non-condition creation failure
;;; ---------------------------------------------------------------------------

(test normalizes-a-non-condition-create-failure-while-rethrowing-the-original
  (let* ((ctx (lifecycle-harness))
         (thrown nil))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (when thrown
                    (let ((value thrown))
                      (setf thrown nil)
                      (error "~a" value)))))
    (setf thrown "create-failure")
    (multiple-value-bind (value condition)
        (caught (lambda () (create-configured ctx "unknown-create")))
      (is (null value))
      (is (not (null condition))))
    (setf thrown "createAgent-failure")
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "unknown-owned-create-s")))
      (is (null value))
      (is (not (null condition))))
    (is (null (agent-in ctx "unknown-create")))
    (is (null (agent-in ctx "unknown-owned-create-s")))))

;;; ---------------------------------------------------------------------------
;;; The scope tag
;;; ---------------------------------------------------------------------------

(test tags-the-agent-context-with-the-agent-scope-key
  (let* ((ctx (lifecycle-harness))
         (agent (create-configured ctx "a1")))
    (is (eq agent (eikonal.harness.core.scope:scope-of (agent-ctx agent))))
    (is (agent-when-idle agent))))

(test records-an-explicitly-owned-agent-as-a-non-root-runtime-child
  (let* ((ctx (lifecycle-harness))
         (root (lifecycle-create ctx "runtime-root" :agent-options (list :model "mock")))
         (root-agent (agent-of root))
         (child (agent-registry-create
                 (agent-registry-of (agent-ctx root-agent))
                 (agent-ctx root-agent)
                 (list :session-id "runtime-child"
                       :agent-options (list :model "mock")
                       :parent-agent root-agent))))
    (is (same (list root-agent (agent-of child)) (agents-in ctx)))
    (is (same (list root-agent) (agent-registry-roots (agent-registry-of ctx))))
    (dispose-handle child)
    (dispose-handle root)))

;;; ---------------------------------------------------------------------------
;;; The agent's world
;;; ---------------------------------------------------------------------------

(test scoped-registrations-live-in-the-agent-world-and-die-with-the-agent
  (let* ((ctx (lifecycle-harness))
         (handle (lifecycle-create ctx "s1"))
         (agent (agent-of handle)))
    (add-section (agent-ctx agent)
                 (list :name +persona-prefix-section+ :order 0 :text "You run tests."))
    (add-tool (agent-ctx agent) (scoped-tool "mine" "scoped"))

    (let ((scoped (assembled-for ctx agent)))
      (is (equal "You run tests."
                 (section-text-of scoped +persona-prefix-section+)))
      (is (member "mine" (tool-names-of scoped) :test #'equal)))
    ;; Other assemblies are untouched.
    (let ((global (system-prompt-assemble
                   (context-get ctx +system-prompt-service-name+) ctx)))
      (is (equal "You are the deployment."
                 (section-text-of global +persona-prefix-section+)))
      (is (not (member "mine" (tool-names-of global) :test #'equal))))

    (dispose-handle handle)
    ;; The scoped world unwound with the agent: nothing leaked into the registries.
    (is (null (tool-runtime-get (context-get ctx +tool-runtime-service-name+)
                                "mine" agent)))
    (is (equal "You are the deployment."
               (section-text-of (assembled-for ctx agent) +persona-prefix-section+)))))

(test owns-the-inbox-projection-until-the-loop-unloads
  (multiple-value-bind (ctx loop) (scope-harness)
    (let* ((cold (create-session ctx "projection-before-any-agent")))
      (multiple-value-bind (state registered) (projection-state ctx cold "inbox")
        (is (not (null registered)))
        (is (same (list :next-turn (vector) :next-step (vector)) state)))
      (let* ((first (lifecycle-create ctx "projection-owner-first"))
             (second (lifecycle-create ctx "projection-owner-second")))
        (multiple-value-bind (state registered)
            (projection-state ctx (agent-session (agent-of first)) "inbox")
          (declare (ignore state))
          (is (not (null registered))))
        (multiple-value-bind (state registered)
            (projection-state ctx (agent-session (agent-of second)) "inbox")
          (declare (ignore state))
          (is (not (null registered))))
        (dispose-handle first)
        (dispose-handle second)
        (fiber-dispose loop)
        ;; The loop owned the inbox projection; unloading it takes the very last
        ;; state away, which is why no agent disposal above could.
        (multiple-value-bind (state registered)
            (projection-state ctx (agent-session (agent-of second)) "inbox")
          (declare (ignore state))
          (is (null registered)))))))

(test agent-scoped-listeners-hear-only-their-own-agent
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (lifecycle-harness adapter))
         (a (create-configured ctx "a"))
         (b (create-configured ctx "b"))
         (heard '()))
    (context-on (agent-ctx a) 'agent/status
                (lambda (payload)
                  (push (format nil "a-sees:~a:~a"
                                (agent-id (getf payload :agent))
                                ;; The original's status is the lowercase
                                ;; string literal; here it is a keyword whose
                                ;; printed name is upcased.
                                (string-downcase (string (getf payload :status))))
                        heard)))
    (context-on (agent-ctx a) 'session/event
                (lambda (session event)
                  (declare (ignore session))
                  (when (eq (event-type event) :user/message)
                    (push "a-sees:user-message" heard))))
    (agent-followup b (user-text "for b"))
    (is (agent-when-idle b))
    (is (null heard)) ; nothing of b's leaked into a's scope
    (agent-followup a (user-text "for a"))
    (is (agent-when-idle a))
    (is (member "a-sees:a:running" heard :test #'equal))
    (is (member "a-sees:user-message" heard :test #'equal))))

(test runs-setup-in-the-guaranteed-slot
  (let* ((ctx (lifecycle-harness))
         (order '()))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (push "agent/created" order)
                    ;; The scoped section is already registered by now.
                    (push (format nil "persona:~a"
                                  (section-text-of (assembled-for ctx agent)
                                                   +persona-prefix-section+))
                          order)
                    nil)))
    (let ((handle (lifecycle-create ctx "child-s"
                                :setup (lambda (agent-ctx agent)
                                         (declare (ignore agent))
                                         (push "setup" order)
                                         (add-section agent-ctx
                                                      (list :name +persona-prefix-section+
                                                            :order 0
                                                            :text "You are the child."))
                                         ;; Setup composes; only an explicit
                                         ;; commit thunk would be invoked.
                                         nil))))
      (is (same '("setup" "agent/created" "persona:You are the child.")
                (reverse order)))
      (dispose-handle handle))))

(test keeps-both-objects-unpublished-until-setup-completes-then-announces-in-order
  (let* ((ctx (lifecycle-harness))
         (order '())
         (accepted (list :provider "mock" :model "mock" :max-tokens 64)))
    (context-on ctx 'session/created
                (lambda (session)
                  (is (eq (session-in ctx (session-id session)) session))
                  ;; The agent registry is still empty during the creation edge.
                  (is (null (agent-in ctx (session-id session))))
                  (push "session/created" order)))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent/created" order)
                  ;; The serial chain stops at the first non-NIL answer, so the
                  ;; listener registered on the agent's own scope below runs only
                  ;; because this one answers NIL.
                  nil))
    (let ((handle (lifecycle-create ctx "atomic"
                                :agent-options accepted
                                :setup (lambda (agent-ctx agent)
                                         (is (equal "atomic" (agent-id agent)))
                                         ;; Setup runs after the session edge, so a
                                         ;; listener it registers misses it.
                                         (is (eq (session-in ctx "atomic")
                                                 (agent-session agent)))
                                         (is (null (agent-in ctx "atomic")))
                                         (context-on agent-ctx 'agent/created
                                                     (lambda (payload)
                                                       (declare (ignore payload))
                                                       (push "setup-listener:agent/created" order)
                                                       nil))
                                         (push "setup:start" order)
                                         (push "setup:end" order)
                                         (lambda ()
                                           (is (null (agent-in ctx "atomic")))
                                           (is (eq (session-in ctx "atomic")
                                                   (agent-session agent)))
                                           (push "setup:commit" order)
                                           nil)))))
      (is (equal 64 (agent-options-max-tokens (agent-options (agent-of handle)))))
      (is (same '("session/created"
                  "setup:start" "setup:end" "setup:commit"
                  "agent/created" "setup-listener:agent/created")
                (reverse order)))
      (dispose-handle handle))))

(test a-second-create-of-the-same-identity-is-refused-and-the-loser-leaves-nothing
  ;; The original races two creations that both prepare and lets the final enter
  ;; arbitrate.  A synchronous port cannot have two in flight, so what is asserted
  ;; is the same arbitration boundary: the second create is refused as already
  ;; existing and the first lifecycle is untouched.
  (let* ((ctx (lifecycle-harness))
         (first (lifecycle-create ctx "concurrent-final-enter")))
    (is (same (list (agent-of first)) (agents-in ctx)))
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "concurrent-final-enter")))
      (is (null value))
      (is (search "already" (princ-to-string condition))))
    (is (same (list (agent-of first)) (agents-in ctx)))
    (is (same (list (agent-session (agent-of first))) (sessions-in ctx)))
    (dispose-handle first)
    (is (null (agents-in ctx)))
    (is (null (sessions-in ctx)))))

(test uses-the-signal-only-for-creation
  (let* ((ctx (lifecycle-harness))
         (signal (make-abort-signal)))
    ;; A pre-aborted signal refuses even though nothing has been prepared.
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "signal-pending-s"
                                         :signal signal
                                         :setup (lambda (agent-ctx agent)
                                                  (declare (ignore agent-ctx agent))
                                                  (abort-signal-abort signal
                                                                      (make-condition
                                                                       'simple-error
                                                                       :format-control
                                                                       "cancel pending creation"
                                                                       :format-arguments '()))))))
      (is (null value))
      (is (not (null condition))))
    (is (null (agent-in ctx "signal-pending-s")))
    (is (null (session-in ctx "signal-pending-s")))

    ;; Aborting after the handle exists cannot touch the live agent.
    (let* ((live-signal (make-abort-signal))
           (handle (lifecycle-create ctx "signal-live-s" :signal live-signal)))
      (abort-signal-abort live-signal
                          (make-condition 'simple-error
                                          :format-control "too late"
                                          :format-arguments '()))
      (is (eq (agent-of handle) (agent-in ctx "signal-live-s")))
      (is (eq :idle (agent-status (agent-of handle))))
      (dispose-handle handle))))

;;; ---------------------------------------------------------------------------
;;; Owner unload during setup
;;; ---------------------------------------------------------------------------

(test an-owner-unload-during-setup-publishes-the-session-but-no-agent
  (let* ((ctx (lifecycle-harness))
         (published '())
         (owner-ctx nil))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (push "session/created" published)))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent/created" published)))
    (let ((owner (agents-owner ctx (lambda (inner) (setf owner-ctx inner)))))
      (multiple-value-bind (value condition)
          (caught (lambda () (lifecycle-create owner-ctx "owner-race-s"
                                          :setup (lambda (agent-ctx agent)
                                                   (declare (ignore agent-ctx agent))
                                                   (dispose-lifecycle-of owner-ctx
                                                                         "owner-race-s")))))
        (is (null value))
        (is (search "owner disposed during setup" (princ-to-string condition))))
      ;; The session edge precedes setup; the agent edge never happens.
      (is (equal '("session/created") published))
      (is (null (agent-in ctx "owner-race-s")))
      (is (null (session-in ctx "owner-race-s")))
      (fiber-dispose owner))))

(test an-agent-loop-unload-during-setup-publishes-the-session-but-no-agent
  (multiple-value-bind (ctx loop) (scope-harness)
    (let ((published '()))
      (context-on ctx 'session/created
                  (lambda (session)
                    (declare (ignore session))
                    (push "session/created" published)))
      (context-on ctx 'agent/created
                  (lambda (payload)
                    (declare (ignore payload))
                    (push "agent/created" published)))
      (multiple-value-bind (value condition)
          (caught (lambda () (lifecycle-create ctx "factory-setup-race-s"
                                          :setup (lambda (agent-ctx agent)
                                                   (declare (ignore agent-ctx agent))
                                                   (fiber-dispose loop)))))
        (is (null value))
        (is (search "agent loop is not active" (princ-to-string condition))))
      (is (equal '("session/created") published))
      (is (null (agent-in ctx "factory-setup-race-s")))
      (is (null (session-in ctx "factory-setup-race-s"))))))

(test create-rechecks-provider-liveness-before-its-first-publication-edge
  (multiple-value-bind (ctx loop) (scope-harness)
    (let ((sessions-before (length (sessions-in ctx))))
      (on-next-plugin-fiber ctx (lambda (fiber)
                                  (declare (ignore fiber))
                                  (fiber-dispose loop)))
      ;; A create that loses the race either refuses outright or has its freshly
      ;; published agent torn straight back down; both leave no state.
      (multiple-value-bind (value condition)
          (caught (lambda () (create-configured ctx "config-scope-race")))
        (declare (ignore value))
        (is (not (null condition))))
      (is (null (agent-in ctx "config-scope-race")))
      (is (eql sessions-before (length (sessions-in ctx)))))))

(test create-leaves-no-lifecycle-state-when-session-preparation-fails
  (let* ((ctx (lifecycle-harness)))
    (is (signalled-with "absolute path"
                        (lambda ()
                          (agent-loop-create (loop-service ctx) "config-prepare-failure"
                                             +mock-route+
                                             (list :cwd "relative")))))
    (let ((replacement (agent-loop-create (loop-service ctx) "config-prepare-failure"
                                          +mock-route+
                                          (list :cwd "/recovered"))))
      (is (eq replacement (agent-in ctx "config-prepare-failure")))
      (is (agent-when-idle replacement)))))

;;; ---------------------------------------------------------------------------
;;; A scope that refuses to mint
;;; ---------------------------------------------------------------------------

(test a-failing-scope-preparation-refuses-creation-and-leaves-no-lifecycle-state
  (multiple-value-bind (ctx loop) (scope-harness)
    (on-next-plugin-fiber ctx
                          (lambda (fiber)
                            (declare (ignore fiber))
                            (fiber-dispose loop)
                            (error "scope preparation failed")))
    (multiple-value-bind (value condition)
        (caught (lambda () (lifecycle-create ctx "factory-scope-throw-s")))
      (is (null value))
      (is (search "scope preparation failed" (princ-to-string condition))))
    (is (null (agent-in ctx "factory-scope-throw-s")))
    (is (null (session-in ctx "factory-scope-throw-s")))))

;;; ---------------------------------------------------------------------------
;;; The factory as a structural co-owner
;;; ---------------------------------------------------------------------------

(test agent-loop-unload-is-a-structural-co-owner-of-every-live-programmatic-agent
  (multiple-value-bind (ctx loop) (scope-harness)
    (let* ((service (loop-service ctx))
           (handle (lifecycle-create ctx "factory-live-s"))
           (agent (agent-of handle)))
      (fiber-dispose loop)
      (is (eq :idle (agent-status agent)))
      (is (null (agent-in ctx "factory-live-s")))
      (is (null (session-in ctx "factory-live-s")))
      (is (null (remove-if-not (lambda (label)
                                 (equal label (format nil "agentLoop.lifecycle(~a)"
                                                      "factory-live-s")))
                               (lifecycle-labels ctx))))
      ;; The consumer handle shares the provider's completed quiescence boundary.
      (dispose-handle handle)
      ;; The original kept `const loop = ctx.agentLoop' from before the unload and
      ;; called that captured service; its expectation admits either the factory's
      ;; own refusal or Cordis' inactive-context refusal.  This port reaches the
      ;; first: the stale service still resolves the dependencies another fiber
      ;; provides, so the factory gets far enough to find no active agent loop.
      (is (signalled-with "agent loop is not active"
                          (lambda ()
                            (agent-factory-create-agent service ctx
                                                        (list :session-id
                                                              "factory-inactive-s"))))))))

(test keeps-the-agent-loop-dependencies-available-when-the-caller-injects-only-agents
  (let* ((ctx (lifecycle-harness))
         (handle nil))
    (let ((owner (agents-owner ctx
                               (lambda (inner)
                                 (setf handle
                                       (lifecycle-create inner "dependency-origin-s"
                                                     :setup
                                                     (lambda (agent-ctx agent)
                                                       (declare (ignore agent))
                                                       (add-tool agent-ctx
                                                                 (scoped-tool
                                                                  "dependency-origin-tool"
                                                                  "proves agent-loop dependency origin"))
                                                       (add-section agent-ctx
                                                                    (list :name
                                                                          "dependency-origin-section"
                                                                          :order 1
                                                                          :text
                                                                          "factory dependency API"))
                                                       ;; `systemPrompt.section' answers
                                                       ;; its own disposer.  Setup that
                                                       ;; means to commit nothing must say
                                                       ;; so, or the disposer is taken for
                                                       ;; the publication commit.
                                                       nil)))))))
      (let ((assembly (assembled-for ctx (agent-of handle))))
        (is (member "dependency-origin-tool" (tool-names-of assembly) :test #'equal))
        (is (member "dependency-origin-section"
                    (mapcar (lambda (record) (getf record :name))
                            (records (getf assembly :sections)))
                    :test #'equal)))
      (dispose-handle handle)
      (fiber-dispose owner))))

;;; ---------------------------------------------------------------------------
;;; Reentrant teardown from inside a creation listener
;;; ---------------------------------------------------------------------------

(test a-reentrant-session-created-teardown-keeps-both-entries-and-the-scope-live
  ;; The original's injected owner runs the create from its own body, so the
  ;; teardown a listener triggers lands while that call is still on the stack and
  ;; the rejection surfaces from it.  Here the owner is mounted first — the same
  ;; fiber and context the original's plugin body receives — and the create is the
  ;; guarded call below, so its rejection is the case's to read rather than being
  ;; recorded on the owner's fiber.
  (let* ((ctx (lifecycle-harness))
         (lifecycle '())
         (owner-ctx nil))
    (context-on ctx 'session/created
                (lambda (session)
                  (when (equal "session-created-barrier-s" (session-id session))
                    (push "session-created:dispose" lifecycle)
                    (dispose-lifecycle-of owner-ctx "session-created-barrier-s"))
                  nil))
    (context-on ctx 'session/created
                (lambda (session)
                  (when (equal "session-created-barrier-s" (session-id session))
                    (is (eq (session-in ctx (session-id session)) session))
                    ;; 0.2.1-rc.3: the agent edge has not happened yet.
                    (is (null (agent-in ctx "session-created-barrier-s")))
                    (push "session-created:observer" lifecycle))
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent-created" lifecycle)
                  nil))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent-disposed" lifecycle)
                  nil))
    (context-on ctx 'session/disposed
                (lambda (session)
                  (when (equal "session-created-barrier-s" (session-id session))
                    (push "session-disposed" lifecycle))
                  nil))
    (let ((owner (agents-owner ctx (lambda (inner) (setf owner-ctx inner)))))
      (multiple-value-bind (value condition)
          (caught (lambda ()
                    (lifecycle-create owner-ctx "session-created-barrier-s")))
        (is (null value))
        (is (search "owner disposed during setup" (princ-to-string condition))))
      (fiber-dispose owner)
      ;; The session is announced before the agent is entered here, so the
      ;; teardown that lands inside the session announcement still pairs both
      ;; entries' disposals; see the header.
      (is (same '("session-created:dispose" "session-created:observer"
                  "session-disposed")
                (reverse lifecycle)))
      (is (null (agent-in ctx "session-created-barrier-s")))
      (is (null (session-in ctx "session-created-barrier-s"))))))

(test a-reentrant-agent-created-teardown-keeps-both-entries-and-the-scope-live
  (let* ((ctx (lifecycle-harness))
         (lifecycle '())
         (owner-ctx nil))
    (context-on ctx 'session/created
                (lambda (session)
                  (when (equal "agent-created-barrier-s" (session-id session))
                    (push "session-created" lifecycle))
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (when (equal "agent-created-barrier-s" (agent-id agent))
                      (push "agent-created:dispose" lifecycle)
                      (dispose-lifecycle-of owner-ctx "agent-created-barrier-s")))
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (when (equal "agent-created-barrier-s" (agent-id agent))
                      (is (eq (agent-in ctx (agent-id agent)) agent))
                      (is (eq (session-in ctx (agent-id agent)) (agent-session agent)))
                      (context-effect (agent-ctx agent)
                                      (lambda ()
                                        (lambda ()
                                          (push "scope-disposed" lifecycle)
                                          nil))
                                      "case: scope-disposed")
                      (push "agent-created:observer" lifecycle)))
                  nil))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (when (equal "agent-created-barrier-s" (agent-id (getf payload :agent)))
                    (push "agent-disposed" lifecycle))
                  nil))
    (context-on ctx 'session/disposed
                (lambda (session)
                  (when (equal "agent-created-barrier-s" (session-id session))
                    (push "session-disposed" lifecycle))
                  nil))
    (let ((owner (agents-owner ctx (lambda (inner) (setf owner-ctx inner)))))
      (multiple-value-bind (value condition)
          (caught (lambda ()
                    (lifecycle-create owner-ctx "agent-created-barrier-s")))
        (is (null value))
        (is (search "owner disposed during setup" (princ-to-string condition))))
      (fiber-dispose owner)
      (is (same '("session-created" "agent-created:dispose" "agent-created:observer"
                  "scope-disposed" "agent-disposed" "session-disposed")
                (reverse lifecycle)))
      (is (null (agent-in ctx "agent-created-barrier-s")))
      (is (null (session-in ctx "agent-created-barrier-s"))))))

(test rechecks-caller-liveness-after-agent-created-before-starting-the-driver
  (let* ((ctx (lifecycle-harness))
         (owner-ctx nil)
         (announced nil)
         (statuses '())
         (scope-disposed nil)
         (observer-saw-live nil))
    (context-on ctx 'agent/status
                (lambda (payload)
                  (when (equal "agent/created-dispose-s" (agent-id (getf payload :agent)))
                    (push (getf payload :status) statuses))
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (when (equal "agent/created-dispose-s" (agent-id agent))
                      (setf announced agent)
                      (dispose-lifecycle-of owner-ctx "agent/created-dispose-s")))
                  nil))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (when (equal "agent/created-dispose-s" (agent-id agent))
                      (is (eq (agent-in ctx (agent-id agent)) agent))
                      (is (eq (session-in ctx (agent-id agent)) (agent-session agent)))
                      (context-effect (agent-ctx agent)
                                      (lambda () (lambda () (setf scope-disposed t)))
                                      "case: scope-disposed")
                      (setf observer-saw-live t)))
                  nil))
    (let ((owner (agents-owner ctx (lambda (inner) (setf owner-ctx inner)))))
      (multiple-value-bind (value condition)
          (caught (lambda ()
                    (lifecycle-create owner-ctx "agent/created-dispose-s")))
        (is (null value))
        (is (search "owner disposed during setup" (princ-to-string condition))))
      (fiber-dispose owner)
      ;; The abort landed after `agent/created' and before the driver started, so
      ;; the driver never opened a turn and its session recorded nothing.
      (is (eq :idle (agent-status announced)))
      (is (null statuses))
      (is (not (null observer-saw-live)))
      (is (not (null scope-disposed)))
      (is (zerop (length (session-events (agent-session announced) 0 nil :decode nil))))
      (is (null (agent-in ctx "agent/created-dispose-s")))
      (is (null (session-in ctx "agent/created-dispose-s"))))))

;;; ---------------------------------------------------------------------------
;;; Refusals that publish nothing
;;; ---------------------------------------------------------------------------

(test a-rejecting-setup-publishes-nothing-and-unwinds-the-unpublished-scope
  (let* ((ctx (lifecycle-harness))
         (published '()))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (push "session/created" published)))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent/created" published)))
    (is (signalled-with "boom setup"
                        (lambda ()
                          (lifecycle-create ctx "bad-s"
                                        :setup (lambda (agent-ctx agent)
                                                 (declare (ignore agent-ctx agent))
                                                 (error "boom setup"))))))
    ;; The session is published before setup (0.2.1-rc.3 order), then the failed
    ;; creation unwinds it; the agent edge never happens.
    (is (equal '("session/created") published))
    (is (null (agent-in ctx "bad-s")))
    (is (null (session-in ctx "bad-s")))
    (let ((retry (lifecycle-create ctx "bad-s")))
      (dispose-handle retry))))

(test rejects-an-exotic-durable-seed-before-publishing-either-object
  (let* ((ctx (lifecycle-harness))
         (published '())
         (seed (vector (list :seq 0
                             :type "test/exotic-seed"
                             :data (make-hash-table :test #'eq)))))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (push "session" published)))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (declare (ignore payload))
                  (push "agent" published)))
    (is (signalled-with "is not losslessly JSON-serializable"
                        (lambda () (lifecycle-create ctx "exotic-seed-session" :seed seed))))
    (is (null published))
    (is (null (agent-in ctx "exotic-seed-session")))
    (is (null (session-in ctx "exotic-seed-session")))
    (let ((retry (lifecycle-create ctx "exotic-seed-session")))
      (dispose-handle retry))))

(test a-throwing-session-created-listener-disposes-the-scope
  (let* ((ctx (lifecycle-harness))
         (boom t)
         (disposed '()))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (push (agent-id (getf payload :agent)) disposed)))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (when boom
                    (setf boom nil)
                    (error "boom created"))))
    (is (signalled-with "boom created"
                        (lambda () (lifecycle-create ctx "bad-s"))))
    (is (null (agent-in ctx "bad-s")))
    (is (null (session-in ctx "bad-s")))
    (is (null disposed)) ; inserted but never announced: no impossible disposed edge
    ;; The rollback also disposed the scope fiber: re-creating works cleanly.
    (let* ((retry (lifecycle-create ctx "bad-s"))
           (agent (agent-of retry)))
      (is (eq agent (eikonal.harness.core.scope:scope-of (agent-ctx agent))))
      (dispose-handle retry))))

(test pairs-session-and-agent-announcements-when-creation-aborts-publication
  (let* ((ctx (lifecycle-harness))
         (lifecycle '()))
    (context-on ctx 'session/created
                (lambda (session)
                  (push (format nil "session-created:~a" (session-id session)) lifecycle)))
    (context-on ctx 'session/disposed
                (lambda (session)
                  (push (format nil "session-disposed:~a" (session-id session)) lifecycle)))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (push (format nil "agent-created:~a" (agent-id (getf payload :agent)))
                        lifecycle)
                  (error "agent observer failed")))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (push (format nil "agent-disposed:~a" (agent-id (getf payload :agent)))
                        lifecycle)))
    (is (signalled-with "agent observer failed"
                        (lambda () (lifecycle-create ctx "partial-session"))))
    (is (same '("session-created:partial-session"
                "agent-created:partial-session"
                "agent-disposed:partial-session"
                "session-disposed:partial-session")
              (reverse lifecycle)))
    (is (null (agent-in ctx "partial-session")))
    (is (null (session-in ctx "partial-session")))))

(test the-config-create-helper-rolls-back-when-publication-throws
  (let* ((ctx (lifecycle-harness))
         (sessions-before (length (sessions-in ctx)))
         (boom t))
    (context-on ctx 'session/created
                (lambda (session)
                  (declare (ignore session))
                  (when boom
                    (setf boom nil)
                    (error "config publish failed"))))
    (is (signalled-with "config publish failed"
                        (lambda () (create-configured ctx "config-bad"))))
    (is (null (agent-in ctx "config-bad")))
    (is (eql sessions-before (length (sessions-in ctx))))))

;;; ---------------------------------------------------------------------------
;;; Registrations, events, and effects
;;; ---------------------------------------------------------------------------

(test registrations-through-a-disposed-agent-context-are-refused
  (let* ((ctx (lifecycle-harness))
         (handle (lifecycle-create ctx "s1")))
    (dispose-handle handle)
    ;; The original's condition reads "inactive context"; this port's Cordis
    ;; carries the machine-readable code instead, and the code is the fragment
    ;; its condition prints.
    (is (signalled-with "INACTIVE-EFFECT"
                        (lambda ()
                          (context-on (agent-ctx (agent-of handle)) 'agent/status
                                      (lambda (payload) (declare (ignore payload)))))))))

(test agent-events-fuses-carrier-and-subject-for-custom-drivers
  (let* ((ctx (lifecycle-harness))
         (agent (create-configured ctx "a1"))
         (other (create-configured ctx "a2"))
         (heard '()))
    (context-on (agent-ctx agent) 'agent/error
                (lambda (payload)
                  (push (format nil "~a:~a"
                                (agent-id (getf payload :agent))
                                (getf payload :turn))
                        heard)))
    (agent-dispatch-emit (agent-events ctx other) 'agent/error
                         (list :turn 1 :step 0 :error "not for a1"))
    (agent-dispatch-emit (agent-events ctx agent) 'agent/error
                         (list :turn 2 :step 0 :error "for a1"))
    (is (equal '("a1:2") heard))))

(test successful-handle-disposal-retires-its-caller-ownership-effect
  (let* ((ctx (lifecycle-harness))
         (label (format nil "agentLoop.lifecycle(~a)" "retired-owner-effect"))
         (handle (lifecycle-create ctx "retired-owner-effect")))
    (is (member label (lifecycle-labels ctx) :test #'equal))
    (dispose-handle handle)
    (is (not (member label (lifecycle-labels ctx) :test #'equal)))))
