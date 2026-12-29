;;;; continuation.lisp --- the continuable orchestration and its activation graph
;;;;
;;;; Port of `packages/subagent/subagent/tests/continuation.spec.ts', the largest
;;;; case file in the package: activation capacity, `startContinuable', image
;;;; prompts, direct-child residency routing, human steering, ownership,
;;;; durability and teardown, review regressions, adjacent-Agent delivery,
;;;; settlement delivery, lifecycle observation, the published API, the error
;;;; boundary, and `interrupt'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A gated model call is a function-valued script entry
;;;;     `GatedAdapter' holds one model call open on a promise the case resolves
;;;;     later, so the case can act while the child is *running*.  There is no
;;;;     event loop here: a scripted entry may be a function of the request, and
;;;;     the synchronous driver calls it from inside the model call.  Every case
;;;;     that acts mid-turn therefore runs its action inside that function and
;;;;     returns the reply the original released by resolving the gate.
;;;;     `ACTING-ENTRY' is the fixture for the common shape: run the case's thunk
;;;;     inside the child's own model call, then answer the reply.
;;;;   An idle Activation is kept resident with parked inbox work
;;;;     A child settles as soon as it is idle with no pending inbox work and no
;;;;     owned children.  Where the original kept a child (or a sibling forest)
;;;;     alive with a held model call, the port keeps it alive with one injected,
;;;;     unclaimed `next-step' message — `PARK-AGENT' — which is the same mechanism
;;;;     the original's own `keeps an idle child resident while its Inbox holds
;;;;     injected context' case uses.  Releasing it is INBOX-REMOVE plus one
;;;;     explicit settlement request.
;;;;   Waiting is not needed
;;;;     `vi.waitFor' and `whenIdle()' have no counterpart: a synchronous driver
;;;;     has already run every wake to quiescence when an operation returns, so
;;;;     `SETTLED-P' is read directly where the original awaited.
;;;;   A lock hold is a scripted window
;;;;     `holdChildLock' and `passSettlementCheck' chain the per-child lock, which
;;;;     this port keeps only as a critical-section depth marker.  The two cases
;;;;     that use them are restructured onto the windows the port does have: the
;;;;     model call and `AGENT-RUN-MAINTENANCE', both of which run the case's own
;;;;     thunk while the child is live.
;;;;   `vi.spyOn' is a replaced collaborator, and a cancel is traced
;;;;     A Common Lisp collaborator cannot be spied on in place.  A free function
;;;;     the seam calls is replaced for the case's extent with
;;;;     WITH-REPLACED-COLLABORATOR: AGENT-REGISTRY-CREATE, AGENT-REGISTRY-RESUME,
;;;;     AGENT-REGISTRY-GET, ESTABLISH-CATALOG-CHILD, LLM-RESOLVE-MODEL-INFO,
;;;;     FINAL-ASSISTANT-OUTPUT and SEND-WAKING are the ones used.  AGENT-CANCEL
;;;;     is a generic function, so a direct dispatch cannot be intercepted the
;;;;     same way; an inert `:AROUND' method records every call into *CANCEL-TRACE*
;;;;     while WITH-CANCEL-TRACE binds it, and AGENT-CANCELS-OF reads the oldest
;;;;     cancel per Agent.  Reading a live Agent's route is the reader
;;;;     AGENT-OPTIONS, and reaching the Activation registry is the two accessors
;;;;     MANAGER-OF / ACTIVATIONS-OF.
;;;;   `ctx.on(...)' is CONTEXT-ON
;;;;     The internal events the original observes are the port's own
;;;;     `agent/created', `agent/disposed', `agent/status', `agent/inbox/inserted',
;;;;     `agent/pre-step', `session/flush', `subagent/start' and `subagent/end';
;;;;     a scripted `internal/dispatch' throw is a listener on the same event.
;;;;   `MemorySettings' is MEMORY-SETTINGS
;;;;     The original subclasses `SettingsProvider'; the port's equivalent is the
;;;;     in-memory provider the sibling suites already keep in tests/.
;;;;   `-0' cannot be spelled
;;;;     `{ maxDepth: -0 }' is refused upstream because a JavaScript `-0' is a
;;;;     distinct number; the integer zero is the only spelling here, so the
;;;;     sub-case is recorded rather than asserted.
;;;;   A caller-reserved identity is stated as a string
;;;;     `SessionId(…)' is a brand over a string; the port passes the string.
;;;;   `structuredClone'-style stale identities are shallow copies
;;;;     `{ ...parent, id: parent.id }' becomes a fresh AGENT carrying the same id,
;;;;     which is the exact-identity test the port's UNAUTHORIZED boundary makes.

(in-package #:eikonal.harness.native.subagent/tests)

(in-suite subagent-suite)

(defun settings-of (ctx)
  "CTX's mounted settings provider."
  (context-get ctx 'settings))

;;; ---------------------------------------------------------------------------
;;; Reaching the manager and its registry
;;; ---------------------------------------------------------------------------

(defun manager-of (ctx)
  "CTX's bound continuation manager, or fail loud."
  (or (eikonal.harness.native.subagent::subagent-runtime-continuations (subagents-of ctx))
      (error "expected a bound continuation manager")))

(defun activations-of (ctx)
  "The manager's sole process-local Activation owner."
  (eikonal.harness.native.subagent::subagent-continuation-manager-activations (manager-of ctx)))

(defun activation-of (ctx child-id)
  "CTX's live Activation for CHILD-ID, or NIL."
  (eikonal.harness.native.subagent::registry-get (activations-of ctx) child-id))

(defun drop-activation (ctx child-id)
  "Remove only the registry entry for CHILD-ID, leaving its Agent live.

The original's `dropContinuationActivation', which the collision case uses."
  (let ((registry (activations-of ctx)))
    (eikonal.harness.threads:with-recursive-lock
        ((eikonal.harness.native.subagent::continuable-activation-registry-state-lock
          registry))
      (remhash child-id
               (eikonal.harness.native.subagent::continuable-activation-registry-resident
                registry))))
  child-id)

(defun drain-manager (ctx)
  "Close manager-wide admission and dispose every live Activation child-first."
  (subagent-continuation-drain (manager-of ctx)))

(defun request-settlement-now (ctx child-id)
  "Ask CHILD-ID's settlement watcher to re-check residency state now."
  (let ((activation (activation-of ctx child-id)))
    (when activation
      (eikonal.harness.native.subagent::request-settlement (activations-of ctx) activation))))

;;; ---------------------------------------------------------------------------
;;; Content, prompts, and observations
;;; ---------------------------------------------------------------------------

(defun message (text)
  "One text content block vector, the original's `message(…)'."
  (vector (list :type :text :text text)))

(defun guidance-text-p (text)
  "Whether TEXT is the continuable return guidance, not caller content."
  (and (>= (length text) 24)
       (string= "Your parent agent id is " text :end2 24)))

(defun user-texts (events)
  "Caller-supplied user message texts in EVENTS, in order, guidance excluded."
  (loop for event in events
        when (and (eq :user/message (event-type event))
                  (not (eq :runtime-context
                           (getf (message-source (event-data event)) :kind))))
          append (loop for block across (message-content (event-data event))
                       when (and (eq :text (content-block-type block))
                                 (not (guidance-text-p (content-block-text block))))
                         collect (content-block-text block))))

(defun queue-prompt (ctx parent child-id content &optional signal)
  "Deliver one host-protocol Queue message to CHILD-ID, answering its inbox id."
  (queue-host-subagent-prompt (subagents-of ctx) parent child-id content
                              (list :kind :user)
                              (or signal (make-abort-signal))))

(defun human-prompt (ctx parent child-id text delivery)
  "Deliver one browser-authored prompt through the control surface.

DELIVERY is :QUEUE or :STEER.  Answers the `(:MESSAGE-ID …)' receipt."
  (subagent-runtime-prompt
   (subagents-of ctx)
   (list :request-id (format nil "request-~a" text)
         :parent-session-id (agent-id parent)
         :child-session-id child-id
         :mode :continuable
         :delivery delivery
         :content (message text))
   (make-abort-signal)))

(defun human-prompt-id (ctx parent child-id text delivery)
  "The accepted inbox id HUMAN-PROMPT answers."
  (getf (human-prompt ctx parent child-id text delivery) :message-id))

(defun join-lines (strings)
  "STRINGS joined with a newline between each, and nothing appended."
  (with-output-to-string (stream)
    (loop for text in strings
          for first = t then nil
          do (unless first (write-char #\Newline stream))
             (write-string text stream))))

(defun settlement-notices (agent)
  "Every settlement notice AGENT holds or logged, in order.

Answers plists of `(:SENDER … :SUMMARY … :TEXT …)', the original's
`settlementNotices'."
  (let* ((inbox (agent-inbox agent))
         (logged (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
                       when (eq :user/message (event-type event))
                         collect (event-data event))))
    (loop for notice in (append logged
                                (coerce (inbox-next-step inbox) 'list)
                                (coerce (inbox-next-turn inbox) 'list))
          for source = (message-source notice)
          when (eq :subagent-settled (getf source :kind))
            collect (list :sender (getf source :sender-session-id)
                          :summary (getf source :summary)
                          :text (join-lines (block-texts (message-content notice)))))))

(defun recorded-starts (ctx)
  "A fresh recorder of `subagent/start' payloads for CTX.  Answers a one-slot box."
  (let ((box (list '())))
    (context-on ctx 'subagent/start (lambda (info) (push info (car box)) nil))
    box))

(defun recorded-ends (ctx)
  "A fresh recorder of `subagent/end' payloads for CTX.  Answers a one-slot box."
  (let ((box (list '())))
    (context-on ctx 'subagent/end (lambda (info) (push info (car box)) nil))
    box))

(defun recorded (box)
  "BOX's payloads, oldest first."
  (reverse (car box)))

(defun record-created-children (ctx parent)
  "A one-slot box holding the most recent non-PARENT agent CTX announces."
  (let ((box (list nil)))
    (watch-created-children ctx parent box)
    box))

(defun park-parent (ctx parent)
  "Reject every pre-step of PARENT so its own turns never spend the script."
  (context-on ctx 'agent/pre-step
              (lambda (payload next)
                (if (eq (getf payload :agent) parent)
                    (list :kind :reject)
                    (funcall next)))))

(defun parked-message (text)
  "One runtime-context user message, the injected context a case parks."
  (create-user-message (message text)
                       (list :kind :runtime-context)))

(defun park-agent (agent &optional (text "parked context"))
  "Inject one unclaimed message so AGENT stays resident while idle.  Answers it."
  (let ((parked (parked-message text)))
    (agent-inject agent parked)
    parked))

(defun %park-on-first-idle (agent text)
  "Park AGENT once, on its first idle transition."
  (let ((parked nil))
    (context-on (eikonal.harness.native.agent:agent-ctx agent) 'agent/status
                (lambda (payload)
                  (when (and (not parked) (eq :idle (getf payload :status)))
                    (setf parked t)
                    (park-agent agent text)))
                :prepend t)))

(defun park-children-on-idle (ctx parent &key park-only (text "parked context"))
  "Keep CTX's children resident by parking one unclaimed message at their first
idle edge.

The original holds a model call open to keep a child resident; a synchronous port
has no such window, so the child is parked as it goes idle.  The listener is
registered from `agent/created', which is before the registry's own settlement
check, so that check observes the pending work.  Parking happens once per child,
so a later notice turn can let it settle again.  PARK-ONLY, when supplied, parks
only the children created at those 1-based positions."
  (let ((count 0))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (incf count)
                      (when (or (null park-only) (member count park-only))
                        (%park-on-first-idle agent text))))
                  nil))))

;;; ---------------------------------------------------------------------------
;;; Whole-forest reads
;;; ---------------------------------------------------------------------------

(defun all-activations (ctx)
  "Every live Activation CTX's registry holds, in table order."
  (let ((found '()))
    (let ((registry (activations-of ctx)))
      (eikonal.harness.threads:with-recursive-lock
          ((eikonal.harness.native.subagent::continuable-activation-registry-state-lock
            registry))
        (maphash (lambda (child-id activation)
                   (declare (ignore child-id))
                   (push activation found))
                 (eikonal.harness.native.subagent::continuable-activation-registry-resident
                  registry))))
    (nreverse found)))

(defun %parked-entries (agent)
  "AGENT's unclaimed runtime-context park messages, in inbox order."
  (remove-if-not (lambda (entry)
                   (eq :runtime-context (getf (message-source entry) :kind)))
                 (coerce (inbox-next-step (agent-inbox agent)) 'list)))

(defun release-all-parked (ctx &key wake)
  "Release every parked child, then re-check every live Activation.

The original's `release.resolve(undefined)': the held model calls finish, the
children go idle, and the settlement watchers release them.

By default the parked context message is withdrawn, which the child's own log
records as cancelled work.  With WAKE the parked child is instead woken so the
context it held runs to a clean turn end, which is what resolving a held model
call did; a case that reads the child's settlement summary needs this, because a
withdrawn message would report the child as stopped rather than finished."
  (dolist (activation (all-activations ctx))
    (let* ((agent (eikonal.harness.native.subagent::activation-agent activation))
           (parked (%parked-entries agent)))
      (when parked
        (if wake
            (agent-followup agent (parked-message "parked release"))
            (dolist (entry parked)
              (inbox-remove (agent-inbox agent) (message-id entry)))))))
  (dolist (activation (all-activations ctx))
    (eikonal.harness.native.subagent::request-settlement (activations-of ctx) activation)))

(defun create-root (ctx id &optional (options (list :provider "mock" :model "mock")))
  "Create one top-level Agent named ID on CTX's loop, the original's
`ctx.agentLoop.create(…)'."
  (agent-loop-create (context-get ctx +agent-loop-service-name+) id options))

;;; ---------------------------------------------------------------------------
;;; One-shot stub providers
;;; ---------------------------------------------------------------------------

(defun settled-completion (value)
  "A completion already settled with VALUE."
  (let ((completion (make-job-completion)))
    (job-completion-settle completion value)
    completion))

(defun stub-one-shot-provider (name &optional (text name))
  "A provider whose one-shot run is already settled when `start' answers.

Stands in for the shipped in-process backends (`subagent-spawn-in-process' and
`subagent-fork-in-process', which the port now carries as their own systems); what
a capacity case pins is that the one-shot lifetime is never counted."
  (make-subagent-provider
   :name name
   :capabilities +no-caps+
   :inherits-parent-context nil
   :start (lambda (request)
            (declare (ignore request))
            (make-subagent-run
             :run-id name
             :local-agent nil
             :result (settled-completion
                      (make-subagent-result :output (vector (list :type :text :text text))
                                            :stop-reason :completed))
             :dispose (lambda () nil)))))

;;; ---------------------------------------------------------------------------
;;; Cancel observation
;;; ---------------------------------------------------------------------------

(defvar *cancel-trace* '()
  "Every AGENT-CANCEL the current case observed, newest first.")

(defvar *cancel-trace-lock*
  (eikonal.harness.threads:make-recursive-lock :name "subagent test cancel trace")
  "Guards *CANCEL-TRACE*: a child's runner thread may cancel while the case reads.")

(defvar *cancel-trace-enabled* nil
  "Whether AGENT-CANCEL records into *CANCEL-TRACE*.

`AGENT-CANCEL' is a generic function, so a call site compiles to a direct
dispatch and replacing the function cell does not intercept it; the case
installs one global `:AROUND' method instead, and that method stays inert
outside a traced case.  The state is thread-shared because the cancel may land
on a child's own runner thread.")

(defmethod agent-cancel :around (agent cause &optional options)
  (when *cancel-trace-enabled*
    (eikonal.harness.threads:with-recursive-lock (*cancel-trace-lock*)
      (push (list agent cause options) *cancel-trace*)))
  (call-next-method))

(defun cancel-trace-entries ()
  "*CANCEL-TRACE*'s entries, oldest first, read under its lock."
  (eikonal.harness.threads:with-recursive-lock (*cancel-trace-lock*)
    (reverse *cancel-trace*)))

(defun first-cancel-per-agent ()
  "*CANCEL-TRACE* reduced to the oldest cancel of each Agent, oldest first.

The original's `observeCancel' records only the first cancel per Agent, because a
teardown cancels twice (the chosen cause, then the handle's own disposal); the
port reproduces that one-observation-per-Agent reading."
  (let ((seen '())
        (kept '()))
    (dolist (entry (cancel-trace-entries))
      (let ((id (agent-id (first entry))))
        (unless (member id seen :test #'equal)
          (push id seen)
          (push entry kept))))
    (nreverse kept)))

(defun agent-cancels-of (agent)
  "*CANCEL-TRACE*'s first entry naming AGENT, oldest first."
  (let ((id (if (typep agent 'agent) (agent-id agent) agent)))
    (remove-if-not (lambda (entry) (equal (agent-id (first entry)) id))
                   (first-cancel-per-agent))))

(defmacro with-cancel-trace (&body body)
  "Run BODY with every AGENT-CANCEL recorded into *CANCEL-TRACE*.

Entries are `(AGENT CAUSE OPTIONS)'.  A replacement for `vi.spyOn(agent,
'cancel')', which the port cannot install per instance.  The trace is installed
globally, not in a dynamic binding, because the cancel can land on a child's
runner thread."
  `(let ((previous-trace *cancel-trace*)
         (previous-enabled *cancel-trace-enabled*))
     (eikonal.harness.threads:with-recursive-lock (*cancel-trace-lock*)
       (setf *cancel-trace* '()
             *cancel-trace-enabled* t))
     (unwind-protect
          (progn ,@body)
       (eikonal.harness.threads:with-recursive-lock (*cancel-trace-lock*)
         (setf *cancel-trace* previous-trace
               *cancel-trace-enabled* previous-enabled)))))

;;; ---------------------------------------------------------------------------
;;; Replacing a collaborator
;;; ---------------------------------------------------------------------------

(defmacro with-replaced-collaborator ((name replacement) &body body)
  "Run BODY with NAME's global function bound to REPLACEMENT, restoring it after."
  (let ((original (gensym "ORIGINAL")))
    `(let ((,original (fdefinition ',name)))
       (unwind-protect
            (progn (setf (fdefinition ',name) ,replacement) ,@body)
         (setf (fdefinition ',name) ,original)))))

;;; ---------------------------------------------------------------------------
;;; Continuable activation capacity
;;; ---------------------------------------------------------------------------

(test rejects-invalid-configured-capacity
  "Every non-positive, fractional, or unsafe capacity is refused at mount."
  (dolist (capacity (list 0 -1 3/2 (1+ 9007199254740991)))
    (let ((ctx (make-context)))
      (unwind-protect
           (is (signals-p (lambda ()
                            (load-plugin ctx 'subagent-runtime
                                         (list :max-active-subagents capacity)))))
        (fiber-dispose (context-fiber ctx))))))

(test layers-editable-depth-over-composition-and-removes-the-section-on-disposal
  "A live settings section overrides the composition entry and leaves on unload."
  (let ((ctx (make-context)))
    (unwind-protect
         (progn
           (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx)
           (let ((fiber (load-plugin ctx 'subagent-runtime (list :max-depth 4))))
             (is (= 4 (subagent-runtime-resolve-max-depth (subagents-of ctx))))
             (settings-update (settings-of ctx)
                              eikonal.harness.native.subagent::+subagent-settings-namespace+
                              (list :max-depth 0))
             (is (= 0 (subagent-runtime-resolve-max-depth (subagents-of ctx))))
             (is (= 2 (subagent-runtime-resolve-max-depth (subagents-of ctx) 2)))
             (is (null (subagent-runtime-resolve-max-depth (subagents-of ctx)
                                                           :provider-managed)))
             ;; `-0' has no distinct spelling here; see the file header.
             (is (signals-p (lambda ()
                              (settings-update
                               (settings-of ctx)
                               eikonal.harness.native.subagent::+subagent-settings-namespace+
                               (list :max-depth -1)))))
             (is (signals-p (lambda ()
                              (settings-update
                               (settings-of ctx)
                               eikonal.harness.native.subagent::+subagent-settings-namespace+
                               (list :max-depth 3/2)))))
             (is (signals-p (lambda ()
                              (settings-update
                               (settings-of ctx)
                               eikonal.harness.native.subagent::+subagent-settings-namespace+
                               (list :max-active-subagents 0)))))
             (is (= 0 (subagent-runtime-resolve-max-depth (subagents-of ctx))))
             (settings-replace (settings-of ctx)
                               eikonal.harness.native.subagent::+subagent-settings-namespace+
                               +empty-object+)
             (is (= 4 (subagent-runtime-resolve-max-depth (subagents-of ctx))))
             (fiber-dispose fiber)
             (is (null (find eikonal.harness.native.subagent::+subagent-settings-namespace+
                             (settings-describe (settings-of ctx))
                             :key (lambda (section) (getf section :ns))
                             :test #'equal)))))
      (fiber-dispose (context-fiber ctx)))))

(test applies-capacity-edits-to-an-existing-root-without-stopping-resident-children
  "Raising and lowering the live cap admits and refuses without releasing a child."
  (let* ((stack (continuable-stack
                 :script (list (text-response "done") (text-response "done")
                               (text-response "done"))
                 :settings t
                 :max-active-subagents 1))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let ((first (start-continuable ctx parent))
          (second nil)
          (third nil))
      (is (eq :activation-limit-reached
              (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (settings-update (settings-of ctx)
                       eikonal.harness.native.subagent::+subagent-settings-namespace+
                       (list :max-active-subagents 2))
      (setf second (start-continuable ctx parent))
      (settings-update (settings-of ctx)
                       eikonal.harness.native.subagent::+subagent-settings-namespace+
                       (list :max-active-subagents 1))
      (is (not (null (activation-of ctx (getf first :child-id)))))
      (is (not (null (activation-of ctx (getf second :child-id)))))
      (is (eq :activation-limit-reached
              (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (settings-update (settings-of ctx)
                       eikonal.harness.native.subagent::+subagent-settings-namespace+
                       (list :max-active-subagents 3))
      (setf third (start-continuable ctx parent))
      ;; The original releases its gates here; the port releases the parked work.
      (release-all-parked ctx)
      (dolist (entry (list first second third))
        (is (eq t (settled-p ctx (getf entry :child-id))))))))

(test defaults-to-eight-live-children-and-reuses-capacity-after-settlement
  "Eight children share the default capacity; a ninth is refused until one ends."
  (let* ((stack (continuable-stack
                 :script (append (loop repeat 8 collect (text-response "done"))
                                 (list (text-response "replacement")))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent :park-only (loop for index from 1 to 8
                                                       collect index))
    (park-parent ctx parent)
    (let ((started (loop repeat 8 collect (start-continuable ctx parent))))
      (is (eq :activation-limit-reached
              (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (release-all-parked ctx)
      (dolist (entry started)
        (is (eq t (settled-p ctx (getf entry :child-id)))))
      (let ((replacement (start-continuable ctx parent)))
        (is (eq t (settled-p ctx (getf replacement :child-id))))))))

(test shares-slots-across-siblings-providers-and-nested-children-while-isolating-roots
  "One capacity spans a continuable forest; an unrelated root keeps its own."
  (let* ((stack (continuable-stack
                 :script (list (text-response "done") (text-response "done")
                               (text-response "done") (text-response "done"))
                 :max-active-subagents 3))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (other (create-root ctx "other-root")))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (park-parent ctx other)
    (let* ((first (start-continuable ctx parent))
           (child (child-agent-of ctx (getf first :child-id)))
           (nested (start-continuable ctx child :provider "fork"))
           (sibling (start-continuable ctx parent)))
      ;; The waiting child is parked too, so its grandchild's notice cannot spend
      ;; the script; it settles once its descendant is gone.
      (park-parent ctx child)
      (is (eq :activation-limit-reached
              (refusal-code-of
               (lambda ()
                 (start-continuable ctx (child-agent-of ctx (getf nested :child-id)))))))
      (is (eq :activation-limit-reached
              (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (let ((independent (start-continuable ctx other)))
        ;; The nested parent keeps its slot while its own child is live.
        (is (not (null (activation-of ctx (getf first :child-id)))))
        (is (eq :activation-limit-reached
                (refusal-code-of (lambda () (start-continuable ctx parent)))))
        (release-all-parked ctx)
        (dolist (entry (list first nested sibling independent))
          (is (eq t (settled-p ctx (getf entry :child-id)))))))))

(test reserves-the-last-slot-before-asynchronous-creation-and-returns-it-after-failure
  "A reservation is taken before the Agent exists and given back when it cannot."
  (let* ((stack (continuable-stack :script (list (text-response "replacement"))
                                   :max-active-subagents 1))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (observed nil))
    (park-parent ctx parent)
    (with-replaced-collaborator
        (agent-registry-create
         (lambda (&rest arguments)
           (declare (ignore arguments))
           (setf observed (refusal-code-of (lambda () (start-continuable ctx parent))))
           (error "creation failed")))
      (is (signalled-with "creation failed" (lambda () (start-continuable ctx parent)))))
    (is (eq :activation-limit-reached observed))
    (let ((replacement (start-continuable ctx parent)))
      (is (eq t (settled-p ctx (getf replacement :child-id)))))))

(test keeps-one-shot-runs-outside-continuable-capacity
  "A one-shot run is a separate lifetime and never spends a continuable slot."
  (let* ((stack (continuable-stack :script (list (text-response "done"))
                                   :max-active-subagents 1))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent :park-only '(1))
    (park-parent ctx parent)
    (let ((child (start-continuable ctx parent)))
      (is (not (null (activation-of ctx (getf child :child-id)))))
      ;; The in-process one-shot driver is a separate package this port does not
      ;; carry yet, so the run is the settled stub the seam's own suite uses.
      (subagent-runtime-register-provider
       (subagents-of ctx)
       (stub-one-shot-provider "one-shot"))
      (let ((run (subagent-runtime-start
                  (subagents-of ctx) "one-shot"
                  (list :label "one-shot work"
                        :prompt (message "one-shot")
                        :parent parent
                        :signal (make-abort-signal)))))
        (is (equalp (vector (list :type :text :text "one-shot"))
                    (subagent-result-output
                     (job-completion-await (subagent-run-result run)))))
        (funcall (subagent-run-dispose run)))
      (is (eq :activation-limit-reached
              (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx (getf child :child-id)))))))

(test checks-cold-resume-but-accepts-messages-to-an-already-resident-child-at-capacity
  "A resident child takes work at capacity; a cold resume needs a free slot."
  (let* ((stack (continuable-stack
                 :script (list (text-response "first")
                               (text-response "busy")
                               (text-response "resumed"))
                 :max-active-subagents 1))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; The second child stays resident; the first settles so its cold resume can
    ;; be tested against a full capacity.
    (park-children-on-idle ctx parent :park-only '(2))
    (park-parent ctx parent)
    (let* ((old (start-continuable ctx parent))
           (old-id (getf old :child-id)))
      (is (eq t (settled-p ctx old-id)))
      (let* ((busy (start-continuable ctx parent))
             (busy-id (getf busy :child-id)))
        (is (not (null (activation-of ctx busy-id))))
        (is (eq :activation-limit-reached
                (refusal-code-of
                 (lambda () (queue-prompt ctx parent old-id (message "resume"))))))
        (is (stringp (queue-prompt ctx parent busy-id (message "queue at capacity"))))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx busy-id)))
        (queue-prompt ctx parent old-id (message "resume"))
        (is (eq t (settled-p ctx old-id)))
        (is (equal '("child task" "resume")
                   (user-texts (stored-events ctx old-id))))))))

(test retains-the-slot-through-disposal-including-cleanup-failure
  "A slot is held until its disposal finishes, even when disposal reports a failure."
  (dolist (fail-disposal (list nil t))
    (let* ((stack (continuable-stack :script (list (text-response "done")
                                                   (text-response "replacement"))
                                     :max-active-subagents 1))
           (ctx (stack-ctx stack))
           (parent (stack-parent stack)))
      (park-children-on-idle ctx parent :park-only '(1))
      (park-parent ctx parent)
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id))
             (activation (activation-of ctx child-id))
             (handle (eikonal.harness.native.subagent::activation-handle activation))
             (original (getf handle :dispose))
             (observed nil)
             (outcome nil))
        (setf (getf handle :dispose)
              (lambda ()
                ;; The reservation is still held while this disposal is open.
                (setf observed
                      (refusal-code-of (lambda () (start-continuable ctx parent))))
                (funcall original)
                (when fail-disposal (error "cleanup report failed"))))
        (setf outcome
              (handler-case
                  (progn
                    (subagent-runtime-drain-continuable-children
                     (subagents-of ctx) parent (list child-id))
                    nil)
                (subagent-error (condition) condition)))
        (is (eq :activation-limit-reached observed))
        (if fail-disposal
            (is (eq :activation-teardown-failed (subagent-error-code outcome)))
            (is (null outcome)))
        (is (eq t (settled-p ctx child-id)))
        (let ((replacement (start-continuable ctx parent)))
          (is (eq t (settled-p ctx (getf replacement :child-id)))))))))

;;; ---------------------------------------------------------------------------
;;; SubagentRuntime.startContinuable
;;; ---------------------------------------------------------------------------

(defun stored-meta (ctx id)
  "ID's stored session header, the original's `loaded.meta'."
  (getf (load-stored-session ctx id) :meta))

(defun event-position-of (events type)
  "The position of the first TYPE event in EVENTS, or NIL."
  (position type events :key #'event-type))

(defun registered-agent-ids (ctx)
  "Every live Agent id CTX's registry holds, in registration order."
  (mapcar #'agent-id (agent-registry-list (context-get ctx +agents-service-name+))))

(defun tool-filter-deny (descriptor)
  "DESCRIPTOR's declared deny list, normalized to a list of strings."
  (let ((value (getf (getf descriptor :tool-filter) :deny)))
    (cond ((null value) nil)
          ((vectorp value) (coerce value 'list))
          (t value))))

(defun start-with (ctx parent &key (provider "spawn") (label "child task")
                                 (prompt "child task") signal child-id
                                 max-depth agent-options persona tool-filter)
  "One continuable start whose request members a case states explicitly."
  (let ((request (list :prompt (message prompt) :parent parent)))
    (when max-depth (setf (getf request :max-depth) max-depth))
    (when agent-options (setf (getf request :agent-options) agent-options))
    (when persona (setf (getf request :persona) persona))
    (when tool-filter (setf (getf request :tool-filter) tool-filter))
    (subagent-runtime-start-continuable
     (subagents-of ctx)
     (append (list :provider provider :label label :request request
                   :signal (or signal (make-abort-signal)))
             (when child-id (list :child-id child-id))))))

(test returns-both-identities-at-inbox-acceptance-without-waiting-for-the-turn-or-the-log
  "Acceptance is the success boundary; the turn and the log follow it."
  (let* ((stack (continuable-stack :script (list (text-response "first answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (adapter (stack-adapter stack))
         (observed '()))
    (context-on ctx 'agent/inbox/inserted
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (push (list :id (message-id (getf payload :message))
                                  :logged-yet
                                  (has-user-text-p (coerce (session-events (agent-session agent) 0 nil :decode nil)
                                                           'list)
                                                   "child task")
                                  :requests (length (scripted-adapter-requests adapter)))
                            observed)))))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (= 36 (length child-id)))
      (is (= 1 (length observed)))
      (is (equal (getf started :message-id) (getf (first observed) :id)))
      (is (null (getf (first observed) :logged-yet)))
      (is (= 0 (getf (first observed) :requests)))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "child task"))))))

(test uses-a-caller-reserved-child-identity-and-rejects-a-duplicate-reservation
  "A stated child id is honored, and a second reservation of it is refused."
  (let* ((stack (continuable-stack :script (list (text-response "reserved answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (reserved "00000000-0000-4000-8000-000000000123"))
    (park-parent ctx parent)
    (let ((started (start-continuable ctx parent :child-id reserved)))
      (is (equal reserved (getf started :child-id)))
      (is (eq :duplicate-child
              (refusal-code-of (lambda () (start-continuable ctx parent
                                                             :child-id reserved)))))
      (is (eq t (settled-p ctx reserved)))
      (is (equal reserved (getf (stored-meta ctx reserved) :id)))
      (is (eq :duplicate-child
              (refusal-code-of (lambda () (start-continuable ctx parent
                                                             :child-id reserved)))))
      (is (null (child-agent-of ctx reserved))))))

(test rejects-without-ids-when-the-provider-has-no-prepare-continuable-capability
  "Method presence IS the capability; a provider without it never runs."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (dispatched nil))
    (subagent-runtime-register-provider
     (subagents-of ctx)
     (make-subagent-provider
      :name "one-shot"
      :capabilities +no-caps+
      :inherits-parent-context nil
      :start (lambda (request) (declare (ignore request)) (setf dispatched t) nil)
      :prepare-continuable nil))
    (is (signalled-with "does not support continuable children"
                        (lambda () (start-continuable ctx parent :provider "one-shot"))))
    (is (null dispatched))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test rejects-synchronously-when-persistence-is-not-configured
  "Continuable children require a persistence backend."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))
                                   :persistence nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (signalled-with "require session persistence"
                        (lambda () (start-continuable ctx parent))))))

(test publishes-the-reserved-child-id-and-appends-the-pre-turn-descriptor
  "The descriptor precedes the first turn and carries no surface metadata."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let* ((events (stored-events ctx child-id))
             (descriptor-index (event-position-of events :subagent/descriptor))
             (turn-index (event-position-of events :turn/start))
             (data (and descriptor-index (event-data (nth descriptor-index events)))))
        (is (not (null descriptor-index)))
        (is (< descriptor-index turn-index))
        (is (eq t (plist-matches-p data (list :version +subagent-descriptor-version+
                                              :mode :continuable
                                              :provider "spawn"
                                              :label "child task"
                                              :agent-provider "mock"
                                              :agent-model "mock"))))
        (is (null (getf data :surface-op))))
      (let ((meta (stored-meta ctx child-id)))
        (is (equal child-id (getf meta :id)))
        (is (equal "parent" (getf meta :parent-session)))
        (is (eq :subagent (getf meta :origin)))))))

(test persists-a-selected-reasoning-effort-and-reapplies-it-on-cold-resume
  "The declared reasoning effort rides the descriptor onto a resumed epoch."
  (let* ((stack (continuable-stack :script (list (text-response "first answer")
                                                 (text-response "resumed answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (efforts '()))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (push (agent-options-reasoning-effort (agent-options agent)) efforts)))
                  nil))
    (park-parent ctx parent)
    (let* ((started (start-with ctx parent
                                :prompt "selected reasoning"
                                :agent-options (list :reasoning-effort "max")))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((descriptor (event-data-of (stored-events ctx child-id) :subagent/descriptor)))
        (is (eq t (plist-matches-p descriptor (list :agent-reasoning-effort "max")))))
      (queue-host-prompt ctx parent child-id "resume selected reasoning")
      (is (eq t (settled-p ctx child-id)))
      (is (equal '("max" "max") (reverse efforts))))))

(test rolls-the-child-back-completely-when-the-caller-signal-aborts-before-acceptance
  "An abort inside the creation window leaves no Activation and no live child."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (controller (make-abort-signal)))
    ;; The window the original aborts in is the child's creation: `setup' runs
    ;; before publication, so this listener fires there.
    (context-on ctx 'agent/created
                (lambda (payload)
                  (unless (eq (getf payload :agent) parent)
                    (abort-signal-abort controller "caller gave up"))
                  nil))
    (is (signals-p (lambda () (start-continuable ctx parent :signal controller))))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test rolls-the-child-back-when-the-signal-aborts-between-publication-and-acceptance
  "An abort in the handoff window leaves no resident child and no queued turn."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (controller (make-abort-signal)))
    ;; `subagent/start` fires once the epoch is resident, before the prompt is
    ;; submitted, so cancelling here lands squarely in the handoff window.
    (context-on ctx 'subagent/start
                (lambda (info)
                  (declare (ignore info))
                  (abort-signal-abort controller "caller gave up")
                  nil)
                :global t)
    (is (signals-p (lambda () (start-continuable ctx parent :signal controller))))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test releases-the-activation-when-the-parent-catalog-append-fails
  "A catalog failure rolls the child back and is the reported failure."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-id "00000000-0000-4000-8000-000000000321")
         (catalog-failure (make-condition 'simple-error
                                          :format-control "catalog append failed")))
    (park-parent ctx parent)
    (with-replaced-collaborator
        (establish-catalog-child
         (lambda (session child descriptor)
           (declare (ignore session child descriptor))
           (error catalog-failure)))
      (is (eq catalog-failure
              (handler-case (progn (start-continuable ctx parent :child-id child-id) nil)
                (error (condition) condition)))))
    ;; The synchronous driver has already run the turn and released the child by
    ;; the time the catalog append runs, so the original's `disposal also failed'
    ;; arm is unreachable here; the released Activation is what is asserted.
    (is (eq t (settled-p ctx child-id)))
    (is (null (event-of (session-events (agent-session parent) 0 nil :decode nil) :subagent/catalog)))))

(test preserves-prompt-admission-failure-when-activation-disposal-also-fails
  "The admission failure survives a failing cleanup, which is only logged."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-id "00000000-0000-4000-8000-000000000322")
         (controller (make-abort-signal)))
    (capture-logger-warnings ctx)
    (context-on ctx 'subagent/start
                (lambda (info)
                  (declare (ignore info))
                  (let* ((activation (activation-of ctx child-id))
                         (handle (eikonal.harness.native.subagent::activation-handle activation))
                         (original (getf handle :dispose)))
                    (setf (getf handle :dispose)
                          (lambda ()
                            (funcall original)
                            (error "activation disposal also failed"))))
                  ;; The port reports the abort as its own cancellation condition;
                  ;; the original re-signals the abort's reason object.
                  (abort-signal-abort controller
                                      (make-condition 'simple-error
                                                      :format-control
                                                      "prompt admission failed"))
                  nil)
                :global t)
    (is (eq :cancelled
            (refusal-code-of (lambda ()
                               (start-continuable ctx parent
                                                  :child-id child-id
                                                  :signal controller)))))
    (is (eq t (settled-p ctx child-id)))
    (is (not (null (warned-about
                    "disposal after admission or catalog append failure also failed:"))))))

(test rolls-an-unpublished-activation-back-when-lifecycle-publication-fails
  "A publication failure rolls the epoch back and ends nothing."
  (let* ((stack (continuable-stack :script (list (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (context-on ctx 'internal/dispatch
                (lambda (mode name arguments dispatch-ctx)
                  (declare (ignore mode arguments dispatch-ctx))
                  ;; The dispatched NAME is the source package's symbol; the
                  ;; canonical key is what both sides agree on.
                  (when (string-equal "SUBAGENT/START" (symbol-name name))
                    (error "start publication failed")))
                :global t)
    (is (signalled-with "start publication failed"
                        (lambda () (start-continuable ctx parent))))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))
    (is (null (recorded ends)))
    (is (null (drain-manager ctx)))))

(test rejects-a-continuable-child-that-would-exceed-the-configured-depth-cap
  "A child deeper than the stated cap is refused with no child created."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (signalled-with "exceeds maxDepth 0"
                        (lambda () (start-with ctx parent :prompt "deep" :max-depth 0))))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test rejects-an-invalid-continuable-depth-cap-before-provider-preparation
  "A cap that cannot be an exact depth is refused before any provider runs."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (signalled-with "non-negative safe integer"
                        (lambda () (start-with ctx parent :prompt "deep" :max-depth 3/2))))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test omits-undeclared-composition-fields-from-the-descriptor
  "A routeless parent with no persona or filter records only what exists."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (routeless (create-root ctx "routeless" nil)))
    (park-parent ctx routeless)
    (let* ((started (start-continuable ctx routeless))
           (child-id (getf started :child-id))
           (descriptor (event-data-of (stored-events ctx child-id) :subagent/descriptor)))
      (is (eq t (plist-matches-p
                 descriptor
                 (list :version +subagent-descriptor-version+
                       :mode :continuable
                       :provider "spawn"
                       :label "child task"))))
      (is (equal '(:version :mode :provider :label)
                 (loop for (key nil) on descriptor by #'cddr collect key)))
      (drain-manager ctx))))

(test records-a-declared-tool-filter-in-the-descriptor
  "A stated tool filter is recorded verbatim in the child's descriptor."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (routeless (create-root ctx "routeless-filtered" nil)))
    (park-parent ctx routeless)
    ;; The original registers one real tool so the filter names something; the
    ;; port's `restrict' refuses an unknown name, so the same tool is registered.
    (eikonal.harness.native.tools:tool-runtime-register
     (context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+) ctx
     (eikonal.harness.native.tools:define-tool
      (list :name "noop"
            :description "does nothing"
            :parameters +empty-object+
            :output (list :schema (list "type" "string")
                          :render (lambda (arguments value)
                                    (declare (ignore arguments))
                                    (vector (list :type :text :text value))))
            :execute (lambda (arguments exec)
                       (declare (ignore arguments exec))
                       +empty-object+))))
    (let* ((started (start-with ctx routeless
                                :prompt "filtered work"
                                :tool-filter (list :deny (vector "noop"))))
           (child-id (getf started :child-id))
           (descriptor (event-data-of (stored-events ctx child-id) :subagent/descriptor)))
      (is (equal '("noop") (tool-filter-deny descriptor)))
      (is (equalp (list :deny (vector "noop")) (getf descriptor :tool-filter)))
      (drain-manager ctx))))

(test cold-resumes-without-inventing-a-model-route-the-descriptor-never-declared
  "A routeless child's descriptor declares no route, and none is invented."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (create-root ctx "routeless-resume" nil)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (descriptor (fold-subagent-descriptor (stored-events ctx child-id)))
           (options (eikonal.harness.native.subagent::%descriptor-agent-options descriptor)))
      (is (eq t (settled-p ctx child-id)))
      ;; The original disposes the whole lifecycle and reconstructs the parent
      ;; identity in a fresh context before cold-resuming the child, then reads
      ;; the resumed Agent's options.  This port refuses to restore a log whose
      ;; record states no provider/model, so the same property is read from the
      ;; reconstruction input the resume would use: no route is invented.
      (is (null (getf options :provider)))
      (is (null (getf options :model)))
      (drain-manager ctx))))

(test continues-turn-numbering-after-an-inherited-fork-prefix-and-pre-turn-descriptor
  "A fork child's first own turn continues the inherited prefix."
  (let* ((stack (continuable-stack :script (list (text-response "parent turn")
                                                 (text-response "forked child"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; Complete one parent turn so fork has a prefix to contribute.
    (parent-turn parent "parent work")
    (is (eq t (agent-when-idle parent)))
    (let* ((started (start-continuable ctx parent :provider "fork"))
           (child-id (getf started :child-id))
           (loaded (load-stored-session ctx child-id))
           (events (coerce (getf loaded :events) 'list))
           (descriptor-index (event-position-of events :subagent/descriptor))
           (child-turn (find :turn/start (nthcdr (1+ descriptor-index) events)
                             :key #'event-type)))
      (is (eq t (settled-p ctx child-id)))
      (is (not (null descriptor-index)))
      (is (eql 2 (getf (event-data child-turn) :turn)))
      (is (eq t (getf (getf loaded :meta) :is-seeded)))
      (is (plusp (getf loaded :inherited-event-count))))))

(test records-the-declared-persona-in-the-descriptor-and-reapplies-it-on-cold-resume
  "A stated persona is recorded and replayed by a resumed epoch."
  (let* ((stack (continuable-stack :script (list (text-response "scoped")
                                                 (text-response "resumed"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-with ctx parent
                                :prompt "scoped work"
                                :persona "You are scoped."))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((descriptor (event-data-of (stored-events ctx child-id) :subagent/descriptor)))
        (is (eq t (plist-matches-p descriptor (list :persona "You are scoped.")))))
      ;; Cold resume reconstructs the declared composition from that descriptor.
      (queue-host-prompt ctx parent child-id "resume it")
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "resume it"))))))

;;; ---------------------------------------------------------------------------
;;; Continuable image Queue prompts
;;; ---------------------------------------------------------------------------

(defun image-block (&optional (id "att-1"))
  "One image content block, the original's `imageBlock'."
  (list :type :image
        :attachment (list :attachment-id id :media-type "image/png"
                          :bytes 1 :width 1 :height 1)))

(defun image-message (text &optional (id "att-1"))
  "One text block followed by one image block."
  (vector (list :type :text :text text) (image-block id)))

(defun has-image-block-p (events)
  "Whether EVENTS holds a user message carrying an image block."
  (and (some (lambda (event)
               (and (eq :user/message (event-type event))
                    (some (lambda (block) (eq :image (content-block-type block)))
                          (message-content (event-data event)))))
             events)
       t))

(defun resolve-model-info-stub (modalities &optional records)
  "A replacement for LLM-RESOLVE-MODEL-INFO answering MODALITIES.

MODALITIES is the input-modality sequence the model accepts, or a function of
`(ctx provider model signal)' the case scripts.  RECORDS, when supplied, is a
box the call's `(provider model)' is pushed onto."
  (lambda (ctx provider model &optional signal)
    (when records (push (list provider model) (car records)))
    (if (functionp modalities)
        (funcall modalities ctx provider model signal)
        (list :input-modalities (coerce modalities 'vector)))))

(test refuses-an-image-follow-up-when-the-child-model-declines-image-input
  "A text-only model refuses an image prompt and leaves no partial message."
  (let* ((stack (continuable-stack :script (list (text-response "child work"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (calls (list '())))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (with-replaced-collaborator
          (llm-resolve-model-info (resolve-model-info-stub (vector :text) calls))
        (is (eq :model-does-not-support-images
                (refusal-code-of
                 (lambda () (queue-prompt ctx parent child-id
                                          (image-message "see this")))))))
      (is (equal '(("mock" "mock")) (reverse (car calls))))
      (is (null (has-user-text-p (stored-events ctx child-id) "see this")))
      (drain-manager ctx))))

(test delivers-an-image-follow-up-to-a-resident-child-when-its-model-accepts-image-input
  "An image-accepting model takes the image prompt into the child's log."
  (let* ((stack (continuable-stack :script (list (text-response "child work"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent :park-only '(1))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (activation-of ctx child-id))))
      (with-replaced-collaborator
          (llm-resolve-model-info (resolve-model-info-stub (vector :text :image)))
        (is (stringp (queue-prompt ctx parent child-id (image-message "compare")))))
      (is (eq t (has-image-block-p (stored-events ctx child-id))))
      (drain-manager ctx))))

(test re-checks-the-disposal-cutoff-when-a-drain-begins-during-a-live-image-capability-read
  "A drain that opens inside the capability read refuses the delivery."
  (let* ((stack (continuable-stack :script (list (text-response "child work"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent :park-only '(1))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (with-replaced-collaborator
          (llm-resolve-model-info
           (lambda (model-ctx provider model &optional signal)
             (declare (ignore model-ctx provider model signal))
             ;; The drain begins while the capability read is open; the delivery
             ;; must re-check its cutoff when the read returns.
             (drain-manager ctx)
             (list :input-modalities #(:text :image))))
        (is (eq :draining
                (refusal-code-of
                 (lambda () (queue-prompt ctx parent child-id (image-message "late")))))))
      (is (eq t (settled-p ctx child-id))))))

(test rejects-a-materialized-image-follow-up-whose-capability-read-raced-a-drain
  "A drain that opens during a materialization closes the new Activation."
  (let* ((stack (continuable-stack :script (list (text-response "child work"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (with-replaced-collaborator
          (llm-resolve-model-info
           (lambda (model-ctx provider model &optional signal)
             (declare (ignore model-ctx provider model signal))
             (drain-manager ctx)
             (list :input-modalities #(:text :image))))
        (is (eq :activation-closing
                (refusal-code-of
                 (lambda () (queue-prompt ctx parent child-id (image-message "late")))))))
      (is (null (has-image-block-p (stored-events ctx child-id)))))))

(test defers-to-the-text-only-projection-when-the-descriptor-declares-no-model-route
  "With no declared route there is no model to refuse against."
  (let* ((stack (continuable-stack :script (list (text-response "child work"))))
         (ctx (stack-ctx stack))
         (parent (create-root ctx "routeless-image" nil))
         (calls (list '())))
    (park-children-on-idle ctx parent :park-only '(1))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (activation-of ctx child-id))))
      (with-replaced-collaborator
          (llm-resolve-model-info (resolve-model-info-stub (vector :text) calls))
        ;; Acceptance is the success boundary: with no declared route the image
        ;; message enters the child's inbox.
        (is (stringp (queue-prompt ctx parent child-id (image-message "unrouted")))))
      (is (null (car calls)))
      (drain-manager ctx))))

;;; ---------------------------------------------------------------------------
;;; Direct-child Queue residency routing
;;; ---------------------------------------------------------------------------

(defun acting-entry (thunk &optional (text "child done"))
  "One model-call entry that runs THUNK while its Agent is live, then answers TEXT.

`GatedAdapter''s held model call has no direct counterpart: the synchronous
driver calls a function-valued entry from inside the model call, which is the
window a case uses to act while the child is `running'."
  (lambda (options)
    (declare (ignore options))
    (funcall thunk)
    (text-response text)))

(test fails-a-cold-follow-up-when-session-query-is-unavailable
  "Without a Session query a cold child cannot be inspected at all."
  (let* ((stack (continuable-stack :script '() :persistence nil :session-query nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (eq :continuation-unavailable
            (refusal-code-of
             (lambda ()
               (queue-prompt ctx parent "cold-without-query" (message "continue"))))))))

(test enqueues-in-the-same-activation-while-it-is-running-preserving-one-inbox-fifo
  "Two follow-ups queue behind the open turn, in call order, on one Activation."
  (let* ((box (list nil))
         (observed '())
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let* ((child (car box))
               (id (agent-id child)))
          (setf observed
                (list (queue-prompt ctx parent id (message "first follow-up"))
                      (queue-prompt ctx parent id (message "second follow-up"))
                      (eq child (child-agent-of ctx id))))))
      "first")
     (text-response "second"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      ;; Both messages queued behind the open turn, in call order.
      (is (not (equal (first observed) (second observed))))
      ;; Still the same Activation: no second child Agent was created.
      (is (eq t (third observed)))
      (is (eq t (settled-p ctx child-id)))
      (is (equal '("child task" "first follow-up" "second follow-up")
                 (user-texts (stored-events ctx child-id)))))))

(test cold-resumes-a-settled-child-into-a-new-activation
  "A settled child is reconstructed from its persisted descriptor."
  (let* ((stack (continuable-stack :script (list (text-response "first")
                                                 (text-response "after resume"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (stringp (queue-prompt ctx parent child-id (message "continue please"))))
      (is (eq t (settled-p ctx child-id)))
      (is (equal '("child task" "continue please")
                 (user-texts (stored-events ctx child-id))))
      ;; One descriptor only: cold resume never re-seeds it.
      (is (= 1 (count :subagent/descriptor (stored-events ctx child-id)
                      :key #'event-type))))))

(test cold-resumes-after-the-initial-provider-unregisters
  "A cold resume needs no provider: the descriptor carries every input."
  (let* ((stack (continuable-stack :script (list (text-response "first")
                                                 (text-response "after resume"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (starts (recorded-starts ctx))
         (ends (recorded-ends ctx)))
    (park-parent ctx parent)
    (let* ((dispose-provider
             (subagent-runtime-register-provider
              (subagents-of ctx) (continuable-provider "retired")))
           (started (start-continuable ctx parent :provider "retired"))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (funcall dispose-provider)
      (is (null (subagent-runtime-get-provider (subagents-of ctx) "retired")))
      (is (stringp (queue-prompt ctx parent child-id
                                 (message "continue without provider"))))
      (is (eq t (settled-p ctx child-id)))
      (is (equal '("retired" "retired")
                 (mapcar (lambda (info) (getf info :provider)) (recorded starts))))
      (is (equal (mapcar (lambda (info) (getf info :run-id)) (recorded starts))
                 (mapcar (lambda (info) (getf info :run-id)) (recorded ends))))
      (is (equal '("child task" "continue without provider")
                 (user-texts (stored-events ctx child-id)))))))

(test wakes-a-waiting-activation-instead-of-cold-resuming-it
  "A resident child that owns a live grandchild is woken on the same Activation."
  (let* ((stack (continuable-stack
                 :script (list (text-response "child done")
                               (text-response "grandchild")
                               (text-response "woken")
                               (text-response "notice turn")
                               (text-response "released"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car box)))
      ;; The child starts its own continuable grandchild, then stays waiting.
      (is (eq :idle (agent-status child)))
      (is (eq child (child-agent-of ctx child-id)))
      (let* ((grandchild (start-continuable ctx child))
             (grandchild-id (getf grandchild :child-id))
             (activation (activation-of ctx child-id)))
        (is (not (null activation)))
        (is (stringp (queue-prompt ctx parent child-id (message "while waiting"))))
        ;; Woken back to running on the SAME Activation: the handle is retained.
        (is (eq activation (activation-of ctx child-id)))
        (is (eq child (child-agent-of ctx child-id)))
        ;; Resolving the held work runs it, so the child's epoch is a finished
        ;; one rather than a cancelled queue.
        (release-all-parked ctx :wake t)
        (is (eq t (settled-p ctx grandchild-id)))
        (is (eq t (settled-p ctx child-id)))
        (let ((texts (user-texts (stored-events ctx child-id))))
          ;; This child is itself a parent, so its grandchild's settlement notice
          ;; is an ordinary later user message in its log.
          (is (equal '("child task" "while waiting") (subseq texts 0 2)))
          (is (search "finished and will do no further work"
                      (join-lines (subseq texts 2)))))))))

(test holds-one-ownership-edge-per-child-a-followup-under-an-existing-hold-is-a-no-op-re-hold
  "The duplicate hold's failure-path release must not drop the established edge."
  (let* ((stack (continuable-stack
                 :script (list (text-response "child done")
                               (text-response "grandchild")
                               (text-response "extra delivery")
                               (text-response "spare"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car box)))
      ;; startContinuable held the child -> grandchild ownership edge; a followup
      ;; from the same managed parent re-holds it as a no-op.
      (let* ((grandchild (start-continuable ctx child))
             (grandchild-id (getf grandchild :child-id))
             (signal (make-abort-signal)))
        (abort-signal-abort signal (list :reason "followup abandoned"))
        (is (eq :cancelled
                (refusal-code-of
                 (lambda ()
                   (queue-prompt ctx child grandchild-id (message "while owned")
                                 signal)))))
        ;; The edge survives the released duplicate hold.
        (is (not (null (member grandchild-id
                               (eikonal.harness.native.subagent::activation-owned-children
                                (activation-of ctx child-id))
                               :test #'equal))))
        ;; The grandchild delivery still completes and settles normally.
        (is (stringp (queue-prompt ctx child grandchild-id (message "after release"))))
        (is (eq t (settled-p ctx grandchild-id)))
        (release-all-parked ctx :wake t)
        (is (eq t (settled-p ctx child-id)))))))

(test rejects-a-parent-that-is-not-the-durable-direct-parent
  "Only the exact durable direct parent may deliver to a child."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (stranger (create-root ctx "stranger")))
      (is (eq t (settled-p ctx child-id)))
      (is (signalled-with "belongs to another parent session"
                          (lambda ()
                            (queue-prompt ctx stranger child-id (message "mine now"))))))))

(test reports-an-unresumable-child-whose-persisted-log-has-no-supported-descriptor
  "Durable identity without continuation state is a NOT_RESUMABLE refusal."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-id "00000000-0000-4000-8000-00000000e0e0"))
    (park-parent ctx parent)
    ;; A one-shot child has durable identity but no supported continuation state.
    (author-child ctx child-id
                  (list :parent-session (agent-id parent) :origin :subagent)
                  (list (list :type :turn/start :data (list :turn 1))
                        (list :type :user/message
                              :data (create-user-message
                                     (vector (list :type :text :text "one-shot work"))
                                     (list :kind :user))
                              :surface-op :append)
                        (list :type :turn/end
                              :data (list :turn 1 :reason (list :kind :completed)))))
    (let ((condition (handler-case
                         (progn (queue-prompt ctx parent child-id (message "continue")) nil)
                       (subagent-error (caught) caught))))
      (is (eq :not-resumable (subagent-error-code condition)))
      (is (equal (format nil
                         "subagent \"~a\" has no supported continuation state and cannot be resumed; choose a different target"
                         child-id)
                 (subagent-error-message condition)))
      (is (null (search "send_message" (princ-to-string condition)))))))

(test reports-an-unknown-child-id-as-unavailable
  "An id with no persisted session cannot be resumed."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (eq :not-resumable
            (refusal-code-of
             (lambda () (queue-prompt ctx parent "missing" (message "hello"))))))))

(test propagates-cancellation-while-inspecting-a-cold-child
  "The follow-up signal aborts the cold inspection."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((signal (make-abort-signal))
            (reason (list :cold-inspection "cold inspection cancelled")))
        (script-query-observe-before ctx (lambda () (abort-signal-abort signal reason)))
        (is (eq :cancelled
                (refusal-code-of
                 (lambda ()
                   (queue-prompt ctx parent child-id (message "cancel me") signal)))))
        (is (equal reason (eikonal.harness.util.timeout:abort-signal-reason signal)))))))

(test preserves-a-subagent-error-raised-while-cold-materializing-a-child
  "A refusal the reconstruction raises keeps its exact class and code."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((failure (make-condition 'unauthorized-error
                                     :message "materialization denied")))
        (with-replaced-collaborator
            (agent-registry-resume
             (lambda (&rest arguments)
               (declare (ignore arguments))
               (error failure)))
          (let ((caught (handler-case
                            (progn (queue-prompt ctx parent child-id (message "continue")) nil)
                          (subagent-error (condition) condition))))
            (is (eq failure caught))
            (is (eq :unauthorized (subagent-error-code caught)))))))))

(test cold-resumes-a-delivery-that-lost-the-race-with-final-disposal
  "A delivery that loses the disposal cutoff cold-resumes instead of being refused."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (raced nil))
    (watch-created-children ctx parent box)
    (adapter-fallback (stack-adapter stack)
                      (text-response "first")
                      (text-response "after the race"))
    (park-children-on-idle ctx parent :park-only '(1))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car box)))
      (is (not (null (activation-of ctx child-id))))
      ;; The only external window this port has onto a closing epoch is the image
      ;; capability read: begin the disposal from inside it, exactly once.
      (with-replaced-collaborator
          (llm-resolve-model-info
           (lambda (model-ctx provider model &optional signal)
             (declare (ignore model-ctx provider model signal))
             (unless raced
               (setf raced t)
               (subagent-runtime-drain-continuable-children
                (subagents-of ctx) parent (list child-id)))
             (list :input-modalities #(:text :image))))
        (is (stringp (queue-prompt ctx parent child-id (image-message "raced")))))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "raced"))))))

;;; ---------------------------------------------------------------------------
;;; Continuable human steering delivery
;;; ---------------------------------------------------------------------------

(test places-resident-steering-in-nextstep-with-its-durable-identity-and-source
  "A steer to a running child lands in nextStep carrying the receipt identity."
  (let* ((box (list nil))
         (observed nil)
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let* ((child (car box))
               (id (agent-id child))
               (receipt (human-prompt ctx parent id "resident steer" :steer))
               (queued (find (getf receipt :message-id)
                             (coerce (inbox-next-step (agent-inbox child)) 'list)
                             :key #'message-id :test #'equal)))
          (setf observed (list receipt queued))))
      "first")
     (text-response "steered"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (let ((receipt (first observed))
            (queued (second observed)))
        (is (stringp (getf receipt :message-id)))
        (is (not (null queued)))
        (is (eq t (plist-matches-p (message-content queued) (message "resident steer"))))
        (is (eq t (plist-matches-p (message-source queued)
                                   (list :kind :user :rpc-id "request-resident steer")))))
      (is (eq t (settled-p ctx child-id))))))

(test cold-resumes-steering-into-nextstep-instead-of-inventing-another-queue
  "A cold steer is rebuilt into nextStep with its receipt identity."
  (let* ((stack (continuable-stack :script (list (text-response "first")
                                                 (text-response "steered"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((receipt (human-prompt ctx parent child-id "cold steer" :steer)))
        (is (eq t (settled-p ctx child-id)))
        (let ((events (stored-events ctx child-id)))
          (is (eq t (some (lambda (event)
                            (and (eq :agent/inbox/spliced (event-type event))
                                 (eq :next-step (getf (event-data event) :target))
                                 (some (lambda (entry)
                                         (equal (getf receipt :message-id)
                                                (message-id entry)))
                                       (coerce (getf (event-data event) :inserted)
                                               'list))))
                          events)))
          (is (eq t (has-user-text-p events "cold steer"))))))))

;;; ---------------------------------------------------------------------------
;;; Continuable child ownership
;;; ---------------------------------------------------------------------------

(test keeps-a-parent-activation-waiting-until-its-child-completes-disposal
  "Child-first: a parent handle is retained while its grandchild is live."
  (let* ((stack (continuable-stack
                 :script (list (text-response "child done")
                               (text-response "grandchild")
                               (text-response "notice turn")
                               (text-response "spare"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (agents (context-get ctx +agents-service-name+))
         (box (record-created-children ctx parent)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car box)))
      (is (equal (list parent) (agent-registry-roots agents)))
      (is (eq t (agent-registry-is-owned-by agents child-id parent)))
      ;; The original also asserts the `schedule_create' tool's scoped visibility;
      ;; the port does not mount the schedule plugin, so that pair is omitted.
      (let ((grandchild (start-continuable ctx child)))
        (is (eq :idle (agent-status child)))
        (is (eq child (child-agent-of ctx child-id)))
        ;; Child-first: the parent handle is retained while the grandchild is live.
        (is (eq child (child-agent-of ctx child-id)))
        (is (not (null (child-agent-of ctx (getf grandchild :child-id)))))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx (getf grandchild :child-id))))
        (is (eq t (settled-p ctx child-id)))))))

(test does-not-add-a-top-level-parent-to-the-waiting-graph
  "The top-level parent stays independently registered after its child settles."
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (eq parent (child-agent-of ctx (agent-id parent)))))))

;;; ---------------------------------------------------------------------------
;;; Continuable durability and teardown
;;; ---------------------------------------------------------------------------

(define-condition flush-listener-failed-error (error)
  ((message :initarg :message :reader flush-listener-failed-error-message))
  (:documentation
   "A flush or teardown boundary a case scripts to fail.

The original throws `new Error('disk full')'; a class carries the text so the
case does not depend on a bare string being read back.")
  (:report (lambda (condition stream)
             (write-string (flush-listener-failed-error-message condition) stream))))

(defun on-child-flush (ctx parent handler)
  "Run HANDLER at each flush of a session whose durable parent is PARENT.

The original's `ctx.on('session/flush', …)' guarded by
`session.header.parentSession'.  Every listener runs inside the flush, which is
the window where the original awaited its gate."
  (context-on ctx 'session/flush
              (lambda (session)
                (when (equal (agent-id parent)
                             (session-header-parent-session (session-header session)))
                  (funcall handler session)))))

(test rechecks-direct-agent-inbox-work-accepted-during-the-final-flush
  "Work accepted while the child's final flush runs keeps the Activation resident."
  (let* ((stack (continuable-stack :script (list (text-response "first answer")
                                                 (text-response "late answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent))
         (flushes 0)
         (cancels-at-first-flush 'none-seen))
    (park-parent ctx parent)
    (on-child-flush
     ctx parent
     (lambda (session)
       (declare (ignore session))
       (incf flushes)
       (when (= flushes 1)
         ;; Nothing has cancelled the child yet, and the follow-up accepted here
         ;; is what the settlement attempt must observe before it settles.
         (setf cancels-at-first-flush (agent-cancels-of (car box)))
         (agent-followup (car box)
                         (create-user-message (message "accepted during flush")
                                              (list :kind :user))))))
    (with-cancel-trace
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id)))
        (is (null cancels-at-first-flush))
        (is (= 2 flushes))
        (is (= 2 (length (served-requests (stack-adapter stack)))))
        (is (eq t (has-assistant-text-p (stored-events ctx child-id) "late answer")))
        (is (eq t (has-user-text-p (stored-events ctx child-id) "accepted during flush")))
        (is (eq t (settled-p ctx child-id)))))))

(test retries-after-session-only-work-completes-during-the-final-flush
  "A durable log write made during the flush re-runs the flush before settling."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent))
         (flushes 0))
    (park-parent ctx parent)
    (on-child-flush
     ctx parent
     (lambda (session)
       (declare (ignore session))
       (incf flushes)
       (when (= flushes 1)
         ;; A peer listener publishing durability state grows the log under the
         ;; settlement attempt, which must flush again before it may settle.
         (session-append (agent-session (car box)) :user/message
                         (create-user-message (message "detached result")
                                              (list :kind :user))
                         :surface-op :append))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (= 2 flushes))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "detached result"))))))

(test keeps-a-child-acquired-during-the-final-flush-before-settling
  "A grandchild acquired while the flush runs keeps its parent resident."
  (let* ((stack (continuable-stack :script (list (text-response "child answer")
                                                 (text-response "grandchild answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent))
         (flushes 0)
         (child-agent nil)
         (grandchild-id nil))
    (park-parent ctx parent)
    (on-child-flush
     ctx parent
     (lambda (session)
       (declare (ignore session))
       (when (zerop flushes)
         (incf flushes)
         ;; The child is idle and its final flush is in flight; acquiring a child
         ;; of the child here is what must block the child's own settlement.
         (setf child-agent (car box))
         (park-children-on-idle ctx child-agent)
         (setf grandchild-id (getf (start-continuable ctx child-agent) :child-id)))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (= 1 flushes))
      (is (not (null grandchild-id)))
      (is (eq child-agent (child-agent-of ctx child-id)))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx grandchild-id)))
      (is (eq t (settled-p ctx child-id))))))

(test lets-explicit-disposal-win-while-the-natural-final-flush-is-pending
  "An explicit drain during the flush disposes the child the flush was pinning."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (held nil))
    (park-parent ctx parent)
    (on-child-flush
     ctx parent
     (lambda (session)
       (declare (ignore session))
       (unless held
         (setf held t)
         (drain-manager ctx))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t held))
      (is (eq t (settled-p ctx child-id))))))

(test rechecks-maintenance-that-claims-the-agent-during-the-final-flush
  "A maintenance task owning the idle phase keeps the child from settling under it."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent))
         (held nil)
         (observed '()))
    (park-parent ctx parent)
    (on-child-flush
     ctx parent
     (lambda (session)
       (declare (ignore session))
       (unless held
         (setf held t)
         (let ((child (car box)))
           ;; Run one maintenance task, as the original's `runMaintenance' does.
           ;; Its completion is what the settlement check may not cross.
           (agent-run-maintenance
            child
            (lambda (signal)
              (setf observed
                    (list :busy (not (agent-when-idle child))
                          :aborted (eikonal.harness.util.timeout:abort-signal-aborted-p signal)
                          :same (eq child (child-agent-of ctx (agent-id child)))))))))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (getf observed :busy)))
      (is (eq nil (getf observed :aborted)))
      (is (eq t (getf observed :same)))
      (is (eq t (settled-p ctx child-id))))))

(test settles-despite-the-persistence-backend-being-disposed-mid-run
  "A backend torn down under the child's open write path never pins the Activation."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        ;; Tear the whole backend down from inside the open write path, as the
        ;; original's `disposePersistence' does while its model call is held.
        (fiber-dispose (continuable-stack-persistence stack)))
      "unconfirmed answer"))
    (capture-logger-warnings ctx)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (= 1 (length (served-requests (stack-adapter stack)))))
      (is (eq t (settled-p ctx child-id)))
      (is (not (warned-about "final session flush"))))))

(test logs-a-failed-final-flush-after-every-listener-settles-without-failing-the-activation
  "One broken flush listener is reported, and the ones behind it still run."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx))
         (peer-flushed nil))
    (capture-logger-warnings ctx)
    (on-child-flush ctx parent
                    (lambda (session)
                      (declare (ignore session))
                      (error 'flush-listener-failed-error :message "disk full")))
    (context-on ctx 'session/flush
                (lambda (session)
                  (when (session-header-parent-session (session-header session))
                    (setf peer-flushed t))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t peer-flushed))
      (is (not (null (warned-about "best-effort final session flush failed"))))
      ;; The Activation still settled, and reported a completed epoch.
      (is (eq t (settled-p ctx child-id)))
      (is (eq :completed (getf (car (last (recorded ends))) :stop-reason))))))

(test logs-a-teardown-failure-reached-through-normal-settlement
  "A handle disposal failure during natural settlement is logged, not fatal."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let* ((activation (activation-of ctx (agent-id (car box))))
               (handle (eikonal.harness.native.subagent::activation-handle activation))
               (real (getf handle :dispose)))
          ;; Fail the handle disposal the natural settlement will reach, after it
          ;; has done its real work — the original's patched `handle.dispose'.
          (setf (getf handle :dispose)
                (lambda ()
                  (funcall real)
                  (error 'flush-listener-failed-error
                         :message "normal settlement cleanup failed")))))
      "answer"))
    (park-parent ctx parent)
    (capture-logger-warnings ctx)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (not (null (warned-about "normal settlement cleanup failed")))))))

;;; ---------------------------------------------------------------------------
;;; Draining, scoped teardown, and materialization races
;;; ---------------------------------------------------------------------------

(defun stale-agent (agent)
  "A fresh Agent carrying AGENT's identity but not its live registry entry.
The original's `{ ...parent, id: parent.id }': the port's authorization boundary
is the exact live entry, so a distinct object with the same id is a stale one."
  (make-instance 'agent :id (agent-id agent)
                        :session (agent-session agent)
                        :inbox (agent-inbox agent)
                        :ctx (agent-ctx agent)))

(defun cancelled-agent-ids ()
  "Distinct Agent ids recorded in the current *CANCEL-TRACE*, oldest first."
  (mapcar (lambda (entry) (agent-id (first entry))) (first-cancel-per-agent)))

(defun park-children-always (ctx parent &key (text "parked context"))
  "Park each non-PARENT child CTX announces at every idle edge.
The original holds a model call open to keep a child resident across a later
operation; the port re-parks at each idle, so the child cannot settle while the
case still needs it."
  (context-on ctx 'agent/created
              (lambda (payload)
                (let ((agent (getf payload :agent)))
                  (unless (eq agent parent)
                    (context-on (agent-ctx agent) 'agent/status
                                (lambda (payload)
                                  (when (eq :idle (getf payload :status))
                                    (park-agent agent text))
                                  nil)
                                :prepend t)))
                nil)))

(test disposes-every-live-activation-forest-child-first-on-manager-teardown
  "Manager teardown disposes the grandchild before its parent; the log survives."
  (let* ((stack (continuable-stack :script (list (text-response "child done")
                                                 (text-response "grandchild"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (disposals '()))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (push (agent-id (getf payload :agent)) disposals)
                  nil))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (let* ((grandchild (start-continuable ctx child))
             (grandchild-id (getf grandchild :child-id)))
        (is (not (null (child-agent-of ctx grandchild-id))))
        (drain-manager ctx)
        (setf disposals (nreverse disposals))
        (let ((grandchild-position (position grandchild-id disposals :test #'equal))
              (child-position (position child-id disposals :test #'equal)))
          (is (not (null grandchild-position)))
          (is (and grandchild-position child-position
                   (< grandchild-position child-position))))
        ;; Durable sessions survive process-local teardown.
        (is (equal child-id (getf (stored-meta ctx child-id) :id)))))))

(test drains-one-parent-forest-without-disabling-a-sibling-parent-forest
  "A scoped drain stops only the selected forest; a sibling parent tree stays live."
  (let* ((stack (continuable-stack
                 :script (list (text-response "target child")
                               (text-response "sibling child")
                               (text-response "target grandchild")
                               (text-response "sibling follow-up"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((sibling-parent (create-root ctx "sibling-parent"))
           (target (start-continuable ctx parent))
           (target-id (getf target :child-id))
           (sibling (start-continuable ctx sibling-parent))
           (sibling-id (getf sibling :child-id))
           (sibling-agent (child-agent-of ctx sibling-id)))
      (let* ((target-child (child-agent-of ctx target-id))
             (grandchild (start-continuable ctx target-child))
             (grandchild-id (getf grandchild :child-id))
             (cancelled '()))
        ;; A repeated drain folds onto the same teardown.
        (with-cancel-trace
          (subagent-runtime-drain-continuable-descendants (subagents-of ctx) (list parent))
          (subagent-runtime-drain-continuable-descendants (subagents-of ctx) (list parent))
          (setf cancelled (cancelled-agent-ids)))
        (is (null (member sibling-id cancelled :test #'equal)))
        (is (not (null (member target-id cancelled :test #'equal))))
        (is (not (null (member grandchild-id cancelled :test #'equal))))
        (is (eq t (settled-p ctx target-id)))
        (is (eq t (settled-p ctx grandchild-id)))
        (is (eq sibling-agent (child-agent-of ctx sibling-id)))
        (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))
        (is (eq :draining
                (refusal-code-of
                 (lambda () (queue-prompt ctx parent target-id (message "too late"))))))
        ;; The sibling forest accepts later work while the target tree is closed.
        (is (stringp (queue-prompt ctx sibling-parent sibling-id (message "still live"))))
        (is (eq t (settled-p ctx sibling-id)))
        ;; The exact root stays closed after its descendants are gone.
        (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))))))

(test retains-a-continuable-root-while-draining-only-its-descendants
  "Draining a root's descendants leaves the root resident until its host releases it."
  (let* ((stack (continuable-stack :script (list (text-response "child")
                                                 (text-response "grandchild"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (grandchild (start-continuable ctx child))
           (grandchild-id (getf grandchild :child-id))
           (cancelled '()))
      (with-cancel-trace
        (subagent-runtime-drain-continuable-descendants (subagents-of ctx) (list child))
        (setf cancelled (cancelled-agent-ids)))
      (is (equal (list grandchild-id) cancelled))
      (is (eq child (child-agent-of ctx child-id)))
      (is (eq t (settled-p ctx grandchild-id)))
      (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx child)))))
      (release-all-parked ctx :wake t)
      (is (eq t (settled-p ctx child-id))))))

(test releases-only-selected-direct-children
  "Only the named direct children settle; a sibling stays resident."
  (let* ((stack (continuable-stack :script (list (text-response "target")
                                                 (text-response "sibling")
                                                 (text-response "grandchild"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((target (start-continuable ctx parent))
           (target-id (getf target :child-id))
           (target-agent (child-agent-of ctx target-id))
           (sibling (start-continuable ctx parent))
           (sibling-id (getf sibling :child-id))
           (sibling-agent (child-agent-of ctx sibling-id))
           (cancel-causes '()))
      (let* ((grandchild (start-continuable ctx target-agent))
             (grandchild-id (getf grandchild :child-id)))
        ;; A repeated id folds to one teardown; an absent id is a no-op.
        (with-cancel-trace
          (subagent-runtime-drain-continuable-children
           (subagents-of ctx) parent
           (list target-id target-id "never-materialized"))
          (setf cancel-causes (mapcar #'second (agent-cancels-of target-agent))))
        (is (member (list :kind :parent) cancel-causes :test #'equal))
        (is (eq sibling-agent (child-agent-of ctx sibling-id)))
        (is (eq t (settled-p ctx target-id)))
        (is (eq t (settled-p ctx grandchild-id)))
        (is (eq sibling-agent (child-agent-of ctx sibling-id)))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx sibling-id)))))))

(test ignores-a-selected-direct-child-that-is-not-resident
  "An absent selected child is an accepted no-op."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (null (subagent-runtime-drain-continuable-children
               (subagents-of ctx) parent (list "settled-child"))))))

(test reports-selected-child-disposal-failures-after-releasing-the-child
  "A selected-child teardown failure is reported, and the child is still released."
  (let* ((stack (continuable-stack :script (list (text-response "target"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (activation (activation-of ctx child-id))
           (handle (eikonal.harness.native.subagent::activation-handle activation))
           (real (getf handle :dispose)))
      (setf (getf handle :dispose)
            (lambda ()
              (funcall real)
              (error 'flush-listener-failed-error :message "selected cleanup failed")))
      (is (eq :activation-teardown-failed
              (refusal-code-of
               (lambda ()
                 (subagent-runtime-drain-continuable-children
                  (subagents-of ctx) parent (list child-id))))))
      (is (eq t (settled-p ctx child-id))))))

(test rejects-selected-child-teardown-through-another-live-parent
  "A live Agent that is not the child's direct parent is refused."
  (let* ((stack (continuable-stack :script (list (text-response "target"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((other (create-root ctx "other-parent"))
           (target (start-continuable ctx parent))
           (target-id (getf target :child-id)))
      (is (eq :unauthorized
              (refusal-code-of
               (lambda ()
                 (subagent-runtime-drain-continuable-children
                  (subagents-of ctx) other (list target-id))))))
      (is (not (null (child-agent-of ctx target-id))))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx target-id))))))

(test rejects-selected-child-teardown-through-a-stale-parent-identity
  "A same-id copy of the parent is not the live registry entry."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (is (eq :unauthorized
            (refusal-code-of
             (lambda ()
               (subagent-runtime-drain-continuable-children
                (subagents-of ctx) (stale-agent parent) '())))))))

(test finds-scoped-descendants-after-an-intermediate-one-shot-agent-leaves-the-registry
  "A descendant's durable ancestry outlives the one-shot Agent that was its parent."
  (let* ((stack (continuable-stack :script (list (text-response "continuable descendant"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (agents (context-get ctx +agents-service-name+))
         (real-create (fdefinition 'agent-registry-create)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    ;; The in-process one-shot driver is a separate package this port does not
    ;; carry, so this provider publishes the same live Agent the run would hold.
    (subagent-runtime-register-provider
     (subagents-of ctx)
     (make-subagent-provider
      :name "one-shot-agent"
      :capabilities +no-caps+
      :inherits-parent-context nil
      :start (lambda (request)
               (declare (ignore request))
               (let ((handle
                       (funcall real-create
                                agents ctx
                                (list :session-id "one-shot-intermediate"
                                      :parent-agent parent
                                      :meta (eikonal.harness.native.subagent::child-session-meta
                                             parent 1 nil)
                                      :agent-options (list :provider "mock" :model "mock")))))
                 (make-subagent-run
                  :run-id "one-shot-intermediate"
                  :local-agent (getf handle :agent)
                  :result (settled-completion
                           (make-subagent-result :output (vector)
                                                 :stop-reason :completed))
                  :dispose (lambda () (funcall (getf handle :dispose))))))))
    (let* ((run (subagent-runtime-start
                 (subagents-of ctx) "one-shot-agent"
                 (list :label "one-shot task"
                       :prompt (message "one-shot task")
                       :parent parent
                       :signal (make-abort-signal))))
           (intermediate (subagent-run-local-agent run)))
      (is (not (null intermediate)))
      (let* ((descendant (start-continuable ctx intermediate))
             (descendant-id (getf descendant :child-id))
             (intermediate-id (agent-id intermediate)))
        (is (not (null (child-agent-of ctx descendant-id))))
        (funcall (subagent-run-dispose run))
        (is (null (agent-registry-get agents intermediate-id)))
        (is (not (null (child-agent-of ctx descendant-id))))
        (with-cancel-trace
          (subagent-runtime-drain-continuable-descendants (subagents-of ctx) (list parent))
          (is (equal (list descendant-id) (cancelled-agent-ids))))
        (is (eq t (settled-p ctx descendant-id)))))))

(test awaits-and-rolls-back-an-admitted-materialization-below-a-scoped-root
  "A scoped drain that begins after publication rolls the new child back."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (real-create (fdefinition 'agent-registry-create)))
    (with-replaced-collaborator
        (agent-registry-create
         (lambda (registry owner-ctx options)
           (let ((handle (funcall real-create registry owner-ctx options)))
             ;; The drain begins after registry publication but before the
             ;; Activation installs, which is the original's awaited window.
             (subagent-runtime-drain-continuable-descendants
              (subagents-of ctx) (list parent))
             handle)))
      (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (is (equal (list (agent-id parent)) (registered-agent-ids ctx))))))

(test ignores-a-stale-scoped-root-without-disabling-its-live-same-id-agent
  "A stale root is not live, so the drain never closes the real Agent's tree."
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (subagent-runtime-drain-continuable-descendants
     (subagents-of ctx) (list (stale-agent parent)))
    (park-parent ctx parent)
    (let ((started (start-continuable ctx parent)))
      (is (eq t (settled-p ctx (getf started :child-id)))))))

(test reports-a-scoped-teardown-failure-after-releasing-the-selected-branch
  "A scoped child's disposal failure is reported, and the branch is released."
  (let* ((stack (continuable-stack :script (list (text-response "target child"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (activation (activation-of ctx child-id))
           (handle (eikonal.harness.native.subagent::activation-handle activation))
           (real (getf handle :dispose)))
      (setf (getf handle :dispose)
            (lambda ()
              (funcall real)
              (error 'flush-listener-failed-error :message "scoped child reap failed")))
      (is (eq :activation-teardown-failed
              (refusal-code-of
               (lambda ()
                 (subagent-runtime-drain-continuable-descendants
                  (subagents-of ctx) (list parent))))))
      (is (eq t (settled-p ctx child-id))))))

(test rejects-new-materialization-and-delivery-once-draining-begins
  "Manager-wide draining refuses both a new child and a later delivery."
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (drain-manager ctx)
      (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))
      (is (eq :draining
              (refusal-code-of
               (lambda () (queue-prompt ctx parent child-id (message "too late")))))))))

(test rejects-an-initial-prompt-when-drain-starts-after-materialization
  "A drain raised by the child's start edge rolls the child and its prompt back."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (accepted '()))
    (context-on ctx 'subagent/start
                (lambda (info)
                  (declare (ignore info))
                  (drain-manager ctx)
                  nil))
    (context-on ctx 'agent/inbox/inserted
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (push (message-id (getf payload :message)) accepted)))
                  nil))
    (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))
    (is (null accepted))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test waits-for-a-published-materialization-to-finish-rollback-before-drain-resolves
  "The drain's teardown follows the rollback it triggered, not the reverse."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (order '()))
    (context-on ctx 'agent/disposed
                (lambda (payload)
                  (unless (eq (getf payload :agent) parent)
                    (push "disposed" order))
                  nil))
    (context-on ctx 'subagent/start
                (lambda (info)
                  (declare (ignore info))
                  (drain-manager ctx)
                  (push "drain" order)
                  nil))
    (is (eq :draining (refusal-code-of (lambda () (start-continuable ctx parent)))))
    (is (equal '("disposed" "drain") (nreverse order)))
    (is (equal (list (agent-id parent)) (registered-agent-ids ctx)))))

(test admits-a-live-follow-up-before-a-later-drain-can-begin-disposal
  "A follow-up admitted while the child is live reaches the inbox before teardown."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; The original holds a gated model call open so the child stays live across
    ;; the delivery; the port re-parks at each idle edge instead.
    (park-children-always ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (order '()))
      (context-on (agent-ctx child) 'agent/inbox/inserted
                  (lambda (payload)
                    (when (member "before drain"
                                  (block-texts (message-content (getf payload :message)))
                                  :test #'string=)
                      (push "enqueue" order))
                    nil))
      (is (stringp (queue-prompt ctx parent child-id (message "before drain"))))
      (is (not (null (child-agent-of ctx child-id))))
      (with-cancel-trace
        (drain-manager ctx)
        (when (agent-cancels-of child) (push "cancel" order)))
      ;; Admission completed in one synchronous span before the drain's cutoff.
      (is (equal '("enqueue" "cancel") (nreverse order)))
      (is (eq t (settled-p ctx child-id))))))

(test has-no-automatic-replay-for-an-accepted-but-unlogged-message
  "A message accepted into the inbox but discarded by teardown never reaches the log."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (delivery '()))
      ;; The original's queued turn never opens because the child is still busy;
      ;; the port holds the child in maintenance, so its delivery stays queued
      ;; and teardown discards it instead of running it.
      (agent-run-maintenance
       child
       (lambda (signal)
         (declare (ignore signal))
         (setf delivery (queue-prompt ctx parent child-id (message "never logged")))
         (drain-manager ctx)))
      (is (stringp delivery))
      (is (eq t (settled-p ctx child-id)))
      ;; Only what actually reached the log is reconstructable.
      (is (not (has-user-text-p (stored-events ctx child-id) "never logged"))))))

;;; ---------------------------------------------------------------------------
;;; Continuable review regressions
;;; ---------------------------------------------------------------------------

(defun text-response-with-reason (text reason)
  "One scripted reply streaming TEXT, then finishing for REASON.

`TEXT-RESPONSE' always finishes `:STOP'; a case that pins the reason the child
itself ended needs the finish chunk written with its own kind."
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
                          (list :type :finish :reason (list :kind reason))))
            'vector)))

(defvar *inbox-interceptor* nil
  "A function consulted by AGENT-FOLLOWUP's and AGENT-STEER's `:AROUND' methods.

It is called as `(AGENT MESSAGE KIND)' with KIND `:FOLLOWUP' or `:STEER', and a
true answer means the interceptor handled the call; NIL falls through to the real
method.  The original patches a live Agent's `followup' and `steer' methods, which
a direct dispatch cannot be intercepted for here, so one global `:AROUND' pair
consults this variable instead and stays inert outside a case that binds it.
This binding is only visible on the binding thread; WITH-INBOX-INTERCEPTOR
installs the case-wide one for a child's runner thread.")

(defvar *installed-inbox-interceptor* nil
  "The case-wide interceptor installed by WITH-INBOX-INTERCEPTOR.")

(defun %inbox-interceptor ()
  "The interceptor in force: the thread's binding, else the case-wide one."
  (or *inbox-interceptor* *installed-inbox-interceptor*))

(defmacro with-inbox-interceptor ((interceptor) &body body)
  "Run BODY with INTERCEPTOR installed for every thread the case reaches.

The delivery being intercepted runs on the target's own runner thread, so the
usual dynamic binding on the case thread would not be visible."
  `(let ((previous *installed-inbox-interceptor*))
     (setf *installed-inbox-interceptor* ,interceptor)
     (unwind-protect
          (progn ,@body)
       (setf *installed-inbox-interceptor* previous))))

(defmethod agent-followup :around ((agent agent) message)
  (if (and (%inbox-interceptor)
           (funcall (%inbox-interceptor) agent message :followup))
      nil
      (call-next-method)))

(defmethod agent-steer :around ((agent agent) message)
  (if (and (%inbox-interceptor)
           (funcall (%inbox-interceptor) agent message :steer))
      nil
      (call-next-method)))

(defun end-info-of (ends position)
  "The POSITION-th (1-based) payload of ENDS, oldest first."
  (nth (1- position) (recorded ends)))

(defun end-info-has-key-p (info key)
  "Whether INFO states KEY at all, as `toBeUndefined' distinguishes."
  (not (null (%plist-tail info key))))

(test rechecks-exact-parent-liveness-after-cold-resume-materialization
  "A cold resume that began under a disposed parent is refused after replay."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (agents (context-get ctx +agents-service-name+))
         (handle (agent-registry-create
                  agents ctx
                  (list :session-id "replaceable-parent"
                        :agent-options (list :provider "mock" :model "mock"))))
         (original (getf handle :agent)))
    (let* ((started (start-continuable ctx original))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (let ((real-resume (fdefinition 'agent-registry-resume))
            (replacement nil))
        (with-replaced-collaborator
            (agent-registry-resume
             (lambda (registry owner-ctx options)
               (let ((resumed (funcall real-resume registry owner-ctx options)))
                 ;; The durable store still holds the parent, so a same-id
                 ;; resume is a distinct exact Agent identity.  The replacement
                 ;; is created through the unmocked bound original, so this
                 ;; wrapper gates only the child's in-flight cold resume.
                 (funcall (getf handle :dispose))
                 (setf replacement
                       (funcall real-resume
                                registry owner-ctx
                                (list :resume-session-id "replaceable-parent"
                                      :agent-options (list :provider "mock" :model "mock"))))
                 resumed)))
          (is (eq :unauthorized
                  (refusal-code-of
                   (lambda ()
                     (queue-prompt ctx original child-id
                                   (message "must not cross parent replacement")))))))
        (is (not (null replacement)))
        (is (eq t (settled-p ctx child-id)))
        (is (not (has-user-text-p (stored-events ctx child-id)
                                  "must not cross parent replacement")))
        (funcall (getf replacement :dispose))))))

(test accepts-a-later-delivery-after-a-follow-up-throws
  "A follow-up that threw leaves no lasting damage; a later delivery is accepted."
  (let* ((box (list nil))
         (observed '())
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let* ((child (car box))
               (id (agent-id child))
               (threw
                 (let ((*inbox-interceptor*
                         (lambda (agent message kind)
                           (declare (ignore message kind))
                           (if (eq agent child)
                               (error 'flush-listener-failed-error
                                      :message "synthetic inbox failure")
                               nil))))
                   (handler-case
                       (progn (queue-prompt ctx parent id (message "throws")) :accepted)
                     (error () :threw))))
               (accepted (queue-prompt ctx parent id (message "accepted later")))
               (queued (find accepted
                             (coerce (inbox-next-turn (agent-inbox child)) 'list)
                             :key #'message-id :test #'equal)))
          (setf observed (list threw accepted queued))))
      "working")
     (text-response "second"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq :threw (first observed)))
      (is (stringp (second observed)))
      (is (not (null (third observed))))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "accepted later"))))))

(test reports-the-childs-own-terminal-reason-not-teardown-success
  "The terminal edge reports the model's own finish reason, not disposal success."
  (let* ((stack (continuable-stack
                 :script (list (text-response-with-reason "partial" :max-tokens))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (eq :max-tokens
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test rejects-a-live-delivery-whose-caller-signal-aborted-before-admission
  "An abort raised before admission refuses the delivery and enqueues nothing."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-always ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (before (length (session-events (agent-session child) 0 nil :decode nil)))
           (signal (make-abort-signal)))
      (is (not (null child)))
      (abort-signal-abort signal "caller gave up")
      (is (eq :cancelled
              (refusal-code-of
               (lambda ()
                 (queue-prompt ctx parent child-id (message "cancelled") signal)))))
      ;; Nothing was enqueued, so no later turn can carry it.
      (drain-manager ctx)
      (is (eq t (settled-p ctx child-id)))
      (is (not (has-user-text-p (stored-events ctx child-id) "cancelled")))
      (is (plusp before)))))

(test reports-this-epochs-own-output-captured-while-the-child-was-still-live
  "Each epoch reports its own answer; a resumed epoch never replays the previous."
  (let* ((stack (continuable-stack :script (list (text-response "first answer")
                                                 (text-response "second answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      ;; Handle disposal unregisters the child, so the edge's content must have
      ;; been captured before that — an after-the-fact lookup would find nothing.
      (is (equalp (vector (list :type :text :text "first answer"))
                  (subagent-run-end-info-last-assistant-message (end-info-of ends 1))))
      ;; A cold resume is a new epoch: it must report its OWN answer, never the
      ;; previous epoch's, which the replayed transcript still contains.
      (is (stringp (queue-prompt ctx parent child-id (message "again"))))
      (is (eq t (settled-p ctx child-id)))
      (is (= 2 (length (recorded ends))))
      (is (equalp (vector (list :type :text :text "second answer"))
                  (subagent-run-end-info-last-assistant-message (end-info-of ends 2)))))))

;;; ---------------------------------------------------------------------------
;;; Continuable review regressions, second batch: the terminal edge
;;; ---------------------------------------------------------------------------

(defun tool-call-response (call-id name args &optional text)
  "One scripted reply calling NAME with ARGS, optionally after streaming TEXT.

The original's `toolCallResponse': the arguments arrive as two deltas and the
finish reason is `:TOOL-CALLS' rather than `:STOP'."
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

(defun usage-only-tool-call-response (call-id name)
  "One scripted reply whose tool call the max-token truncation rule drops.

The original's inline second entry of `keeps the epoch's earlier text past a
final empty usage-only message': a finished tool-call block plus usage, with the
finish reason `:MAX-TOKENS'.  The assembler drops the tool call, so the recorded
assistant message is empty and the epoch's earlier answer stays the last one."
  (vector (list :type :block-start :index 0 :block-type :tool-call)
          (list :type :tool-call-delta :index 0 :id call-id :name name
                :arguments-delta "{}")
          (list :type :block-end :index 0
                :block (list :type :tool-call :id call-id :name name
                             :arguments "{}"))
          (list :type :usage :usage (list :input-tokens 20 :output-tokens 5))
          (list :type :finish :reason (list :kind :max-tokens))))

(defun register-noop-tool (ctx)
  "Register one side-effect-free tool the tool-call cases can dispatch."
  (eikonal.harness.native.tools:tool-runtime-register
   (context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+) ctx
   (eikonal.harness.native.tools:define-tool
    (list :name "noop"
          :description "does nothing"
          :parameters +empty-object+
          :output (list :schema (list "type" "object"
                                      "additionalProperties" nil
                                      "properties" +empty-object+)
                        :render (lambda (arguments value)
                                  (declare (ignore arguments value))
                                  (vector (list :type :text :text "noop"))))
          :execute (lambda (arguments execution)
                     (declare (ignore arguments execution))
                     +empty-object+)))))

(defun inject-handle-disposal-failure (ctx child-id message)
  "Make CHILD-ID's Activation handle disposal run, then throw MESSAGE.

The original's `activation.handle.dispose = async () => { await real(); throw }'.
Answers CHILD-ID."
  (let* ((activation (activation-of ctx child-id))
         (handle (eikonal.harness.native.subagent::activation-handle activation))
         (real (getf handle :dispose)))
    (setf (getf handle :dispose)
          (lambda ()
            (funcall real)
            (error 'flush-listener-failed-error :message message)))
    child-id))

(defun capture-failure (message)
  "A FINAL-ASSISTANT-OUTPUT replacement that throws MESSAGE.

The original replaces `activation.observer.capture' with a throwing function;
the observer's capture closure is what calls FINAL-ASSISTANT-OUTPUT, so replacing
that function is the same injection without a read-only slot write."
  (lambda (events)
    (declare (ignore events))
    (error 'flush-listener-failed-error :message message)))

(test keeps-the-epochs-earlier-text-past-a-final-empty-usage-only-message
  "A usage-only max-tokens step does not replace the epoch's earlier answer."
  (let* ((stack (continuable-stack
                 :script (list (tool-call-response "t1" "noop" +empty-object+
                                                   "partial one")
                               (usage-only-tool-call-response "t2" "noop"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (register-noop-tool ctx)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (eq :max-tokens
              (subagent-run-end-info-stop-reason (end-info-of ends 1))))
      (is (equalp (vector (list :type :text :text "partial one")
                          (list :type :tool-call :id "t1" :name "noop"
                                :arguments "{}"))
                  (subagent-run-end-info-last-assistant-message (end-info-of ends 1)))))))

(test reports-a-resumed-epoch-that-opened-no-turn-without-the-previous-answer
  "A refused resumed epoch reports no output, never the replayed previous answer."
  (let* ((stack (continuable-stack :script (list (text-response "first answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (ends (recorded-ends ctx)))
      (is (eq t (settled-p ctx child-id)))
      ;; Block the resumed prompt so this epoch produces nothing of its own.
      (context-on ctx 'agent/pre-step
                  (lambda (payload next)
                    (if (eq (getf payload :agent) parent)
                        (funcall next)
                        (list :kind :reject))))
      (is (stringp (queue-prompt ctx parent child-id (message "again"))))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (not (end-info-has-key-p (end-info-of ends 1) :last-assistant-message)))
      (is (eq :refusal
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test reports-handle-disposal-failure-on-the-terminal-edge
  "A failed handle disposal reports the epoch as an error, not a success."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (inject-handle-disposal-failure ctx child-id "scoped cleanup failed")
      (is (eq :activation-teardown-failed
              (refusal-code-of (lambda () (drain-manager ctx)))))
      (is (= 1 (length (recorded ends))))
      (is (eq :error
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test reports-a-pre-disposal-teardown-failure-on-the-terminal-edge
  "A failed terminal capture reports the epoch as an error and rejects the drain."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (with-replaced-collaborator
          (eikonal.harness.native.subagent::final-assistant-output (capture-failure "capture failed"))
        (is (eq :activation-teardown-failed
                (refusal-code-of (lambda () (drain-manager ctx))))))
      (is (= 1 (length (recorded ends))))
      (is (eq :error
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test releases-a-naturally-settled-activation-when-terminal-capture-fails
  "A natural settlement whose capture fails still releases the Activation."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (with-replaced-collaborator
          (eikonal.harness.native.subagent::final-assistant-output (capture-failure "capture failed"))
        (release-all-parked ctx))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (eq :error
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test preserves-independent-pre-disposal-and-handle-disposal-failures
  "Two independent teardown failures are both reported, and the Activation releases."
  (let* ((stack (continuable-stack :script (list (text-response "answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (inject-handle-disposal-failure ctx child-id "scoped cleanup failed")
      (let ((failure
              (with-replaced-collaborator
                  (eikonal.harness.native.subagent::final-assistant-output
                   (capture-failure "capture failed"))
                (handler-case (progn (drain-manager ctx) nil)
                  (activation-teardown-failed-error (condition) condition)))))
        (is (not (null failure)))
        (is (eq :activation-teardown-failed (subagent-error-code failure)))
        (is (not (null (search "capture failed" (princ-to-string failure)))))
        (is (not (null (search "scoped cleanup failed" (princ-to-string failure))))))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends)))))))

(test cancels-a-running-turn-before-the-best-effort-final-flush
  "Teardown cancels the child before its final flush, so the flush covers it."
  (let* ((stack (continuable-stack :script (list (text-response "slow"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (with-cancel-trace
        (let ((flushes '()))
          (on-child-flush ctx parent
                          (lambda (session)
                            (declare (ignore session))
                            (push (not (null (cancel-trace-entries))) flushes)))
          (drain-manager ctx)
          (is (not (null (agent-cancels-of child-id))))
          (setf flushes (nreverse flushes))
          (is (not (null flushes)))
          (is (eq t (car (last flushes)))))))))

;;; ---------------------------------------------------------------------------
;;; Continuable review regressions, third batch: residency and settlement
;;; ---------------------------------------------------------------------------

(defun park-child-with-source-once (ctx parent source text)
  "Park each non-PARENT child once, at its first idle edge, with SOURCE-sourced TEXT.

The original holds a gated model call open; a synchronous port parks the child as
it goes idle, which is the same unclaimed next-step work the residency rule keys
on.  The source is the case's own, because one sub-case pins a non-plugin kind."
  (let ((count 0))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (incf count)
                      (let ((parked nil))
                        (context-on (agent-ctx agent) 'agent/status
                                    (lambda (payload)
                                      (when (and (not parked)
                                                 (eq :idle (getf payload :status)))
                                        (setf parked t)
                                        (agent-inject
                                         agent
                                         (create-user-message (message text) source)))
                                      nil)
                                    :prepend t))))
                  nil))))

(test releases-an-accepted-message-that-is-discarded-instead-of-run
  "An accepted message the teardown discards never reaches the log."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (delivery '()))
      (agent-run-maintenance
       child
       (lambda (signal)
         (declare (ignore signal))
         ;; Queue a turn while the child is busy, then tear the manager down so
         ;; the accepted message is discarded rather than dequeued.
         (setf delivery (queue-prompt ctx parent child-id (message "discarded")))
         (drain-manager ctx)))
      (is (stringp delivery))
      (is (eq t (settled-p ctx child-id)))
      (is (not (has-user-text-p (stored-events ctx child-id) "discarded"))))))

(test settles-after-removing-the-last-message-from-an-idle-parked-inbox
  "An idle child with one parked message settles once that message is removed."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (queued nil))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (setf queued (queue-prompt ctx parent (agent-id child) (message "queued")))
          (subagent-runtime-interrupt
           (subagents-of ctx) (agent-id child)
           (list :kind :user :parent-session-id (agent-id parent)))))
      "working"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (request-settlement-now ctx child-id)
      (is (not (null (child-agent-of ctx child-id))))
      (is (eq t (inbox-remove (agent-inbox child) queued)))
      (request-settlement-now ctx child-id)
      (is (eq t (settled-p ctx child-id))))))

(test keeps-a-maintenance-task-that-claimed-the-idle-phase-after-whenidle-resolved
  "A maintenance task owning the idle phase keeps the child resident under it."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (aborted 'unset)
           (resident 'unset))
      (agent-run-maintenance
       child
       (lambda (signal)
         ;; The settlement check the deferred caller would run lands here, under
         ;; the child's own maintenance task, and must observe the busy child.
         (request-settlement-now ctx child-id)
         (setf aborted (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
         (setf resident (not (null (child-agent-of ctx child-id))))))
      (is (eq nil aborted))
      (is (eq t resident))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id))))))

(test settles-when-maintenance-finishes-after-losing-the-idle-phase
  "A check that ran under the maintenance task settles once the task finishes."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (agent-run-maintenance
       child
       (lambda (signal)
         (declare (ignore signal))
         ;; The check runs while the task holds the phase: it returns without
         ;; settling, and nothing is left to wait on once the task ends.
         (request-settlement-now ctx child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id))))))

(test keeps-an-idle-child-resident-while-its-inbox-holds-injected-context
  "Injected next-step context keeps an idle child resident, whatever its source."
  (dolist (source (list (list :kind :tool-jobs)
                        (list :kind :team-message :team-id "t-1")))
    (let* ((stack (continuable-stack :script (list (text-response "working"))))
           (ctx (stack-ctx stack))
           (parent (stack-parent stack)))
      (park-parent ctx parent)
      (park-child-with-source-once ctx parent source "parked context")
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id))
             (child (child-agent-of ctx child-id)))
        (is (not (null child)))
        (is (= 1 (length (coerce (inbox-next-step (agent-inbox child)) 'list))))
        (request-settlement-now ctx child-id)
        (is (not (null (child-agent-of ctx child-id))))
        (let ((parked (first (coerce (inbox-next-step (agent-inbox child)) 'list))))
          (is (eq t (inbox-remove (agent-inbox child) (message-id parked)))))
        (request-settlement-now ctx child-id)
        (is (eq t (settled-p ctx child-id)))))))

(test keeps-an-idle-child-resident-while-plugin-sourced-steering-stays-unclaimed
  "Plugin steering from a still-waking driver keeps the child resident until claimed."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (steered nil))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (setf steered
                (create-user-message (message "Cordis Host handler failed")
                                     (list :kind :cordis-host-runner)))
          (agent-steer child steered)
          (subagent-runtime-interrupt
           (subagents-of ctx) (agent-id child)
           (list :kind :user :parent-session-id (agent-id parent)))))
      "working"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (request-settlement-now ctx child-id)
      (is (not (null (child-agent-of ctx child-id))))
      (is (eq t (inbox-remove (agent-inbox child) (message-id steered))))
      (request-settlement-now ctx child-id)
      (is (eq t (settled-p ctx child-id))))))

(test keeps-an-idle-child-resident-while-an-interrupted-turn-leaves-human-steering-parked
  "Human steering an interrupted turn never claimed keeps the child resident."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (human-prompt ctx parent (agent-id child) "steered" :steer)
          (subagent-runtime-interrupt
           (subagents-of ctx) (agent-id child)
           (list :kind :user :parent-session-id (agent-id parent)))))
      "working"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (let ((parked (first (coerce (inbox-next-step (agent-inbox child)) 'list))))
        (is (not (null parked)))
        (request-settlement-now ctx child-id)
        (is (not (null (child-agent-of ctx child-id))))
        (is (eq t (inbox-remove (agent-inbox child) (message-id parked)))))
      (request-settlement-now ctx child-id)
      (is (eq t (settled-p ctx child-id))))))

(test settles-after-a-delivery-discarded-inside-its-own-admission-window
  "A delivery cancelled by a synchronous inbox observer leaves no phantom activity."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (delivery '()))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (context-on (agent-ctx child) 'agent/inbox/inserted
                      (lambda (payload)
                        (when (member "doomed"
                                      (block-texts (message-content (getf payload :message)))
                                      :test #'string=)
                          (agent-cancel child (list :kind :user)))
                        nil))
          (setf delivery (queue-prompt ctx parent (agent-id child) (message "doomed")))))
      "working"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (stringp delivery))
      (is (eq t (settled-p ctx child-id)))
      (is (not (has-user-text-p (stored-events ctx child-id) "doomed"))))))

(test settles-after-a-later-delivery-discards-older-queued-work
  "A cancelling delivery discards the older queued turn as well as its own."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (first-delivery '())
         (second-delivery '()))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (setf first-delivery (queue-prompt ctx parent (agent-id child) (message "queued")))
          (context-on (agent-ctx child) 'agent/inbox/inserted
                      (lambda (payload)
                        (when (member "doomed"
                                      (block-texts (message-content (getf payload :message)))
                                      :test #'string=)
                          (agent-cancel child (list :kind :user)))
                        nil))
          (setf second-delivery (queue-prompt ctx parent (agent-id child) (message "doomed")))))
      "working"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (stringp first-delivery))
      (is (stringp second-delivery))
      (is (eq t (settled-p ctx child-id)))
      (is (not (has-user-text-p (stored-events ctx child-id) "queued")))
      (is (not (has-user-text-p (stored-events ctx child-id) "doomed"))))))

(test reports-a-prompt-a-pre-step-rejection-discarded-as-refusal
  "A first prompt a pre-step rejection discards settles the epoch as refusal."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (park-parent ctx parent)
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (eq (getf payload :agent) parent)
                      (funcall next)
                      (list :kind :reject))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (eq :refusal
              (subagent-run-end-info-stop-reason (end-info-of ends 1)))))))

(test retains-the-activation-while-an-accepted-message-is-still-in-the-inbox
  "The child stays published through the enqueue window, then runs the queued turn."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (registered-at-enqueue '())
         (queued '()))
    (watch-created-children ctx parent box)
    (context-on ctx 'agent/inbox/inserted
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (when (equal (agent-id parent)
                                 (session-header-parent-session
                                  (session-header (agent-session agent))))
                      (push (eq agent (child-agent-of ctx (agent-id agent)))
                            registered-at-enqueue)))
                  nil))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (setf queued (queue-prompt ctx parent (agent-id (car box)) (message "queued"))))
      "first")
     (text-response "second"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null registered-at-enqueue)))
      (is (not (member nil registered-at-enqueue)))
      (is (stringp queued))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-user-text-p (stored-events ctx child-id) "queued"))))))

(defun agent-message-deliveries (session)
  "The `user/message' events SESSION records whose source is an adjacent Agent."
  (loop for event across (session-events session 0 nil :decode nil)
        when (and (eq :user/message (event-type event))
                  (eq +agent-message-source-kind+
                      (getf (message-source (event-data event)) :kind)))
          collect (event-data event)))

(test rejects-a-stale-sender-before-resolving-either-adjacent-target
  "A sender that is only a copy of a live Agent is refused before any addressing."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         ;; A shallow clone: the identity string matches, the object does not.
         (stale (fake-parent (agent-id parent))))
    (is (eq :unauthorized
            (refusal-code-of
             (lambda ()
               (subagent-runtime-send-message
                (subagents-of ctx) stale "target" (message "stale")
                (list :signal (make-abort-signal)))))))))

(test explains-that-a-host-owned-child-session-is-not-a-resident-continuable-child
  "A host-created child Session cannot address its parent the way a child Activation can."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-id "host-owned-child"))
    (let ((host (agent-loop-create
                 (context-get ctx +agent-loop-service-name+)
                 child-id
                 (list :provider "mock" :model "mock")
                 (list :parent-session (agent-id parent) :origin :subagent))))
      (let ((condition (handler-case
                           (progn
                             (subagent-runtime-send-message
                              (subagents-of ctx) host (agent-id parent)
                              (message "cannot report")
                              (list :signal (make-abort-signal)))
                             nil)
                         (subagent-error (caught) caught))))
        (is (eq :unauthorized (subagent-error-code condition)))
        (is (equal (format nil
                           "agent \"~a\" is not a resident continuable child and cannot send to parent \"~a\""
                           child-id (agent-id parent))
                   (subagent-error-message condition)))))))

(test steers-an-idle-direct-parent-and-preserves-sender-attribution
  "A child's message steers an idle direct parent, carrying durable attribution."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (message-id nil))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (setf message-id
              (subagent-runtime-send-message
               (subagents-of ctx) (car box) (agent-id parent)
               (message "an explicit message")
               (list :signal (make-abort-signal)))))
      "child answer")
     (text-response "parent report ack")
     (text-response "parent settlement ack"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (delivered (first (agent-message-deliveries (agent-session parent)))))
      (is (stringp message-id))
      (is (not (null delivered)))
      (is (equal message-id (message-id delivered)))
      (is (equal (list :kind +agent-message-source-kind+
                       :form :relay
                       :sender-session-id child-id)
                 (message-source delivered)))
      (is (equalp (vector (list :type :text :text
                                (format nil "Agent ~a sent a message: " child-id))
                          (list :type :text :text "an explicit message"))
                  (message-content delivered)))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (has-assistant-text-p (coerce (session-events (agent-session parent) 0 nil :decode nil) 'list)
                                      "parent report ack")))
      (is (eq t (has-assistant-text-p (coerce (session-events (agent-session parent) 0 nil :decode nil) 'list)
                                      "parent settlement ack"))))))

(test rejects-child-to-parent-delivery-when-the-direct-parent-is-not-live
  "An unresolvable direct parent is a PARENT_UNAVAILABLE refusal."
  (let* ((stack (continuable-stack :script (list (text-response "child answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (real-get (fdefinition 'agent-registry-get)))
      (is (not (null child)))
      (with-replaced-collaborator
          (agent-registry-get
           (lambda (registry id)
             (if (equal id (agent-id parent))
                 nil
                 (funcall real-get registry id))))
        (is (eq :parent-unavailable
                (refusal-code-of
                 (lambda ()
                   (subagent-runtime-send-message
                    (subagents-of ctx) child (agent-id parent)
                    (message "cannot arrive")
                    (list :signal (make-abort-signal))))))))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id))))))

(test translates-direct-parent-steer-rejection-into-an-availability-error
  "A rejection from the target's own steer becomes PARENT_UNAVAILABLE with its cause."
  (let* ((stack (continuable-stack :script (list (text-response "child answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (rejection (make-condition 'simple-error
                                    :format-control "parent closed admission"))
         (caught nil))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (with-replaced-collaborator
          (eikonal.harness.native.subagent::send-waking
           (lambda (&rest arguments)
             (declare (ignore arguments))
             (error rejection)))
        (setf caught
              (handler-case
                  (progn
                    (subagent-runtime-send-message
                     (subagents-of ctx) child (agent-id parent)
                     (message "cannot arrive")
                     (list :signal (make-abort-signal)))
                    nil)
                (subagent-error (condition) condition))))
      (is (typep caught 'parent-unavailable-error))
      (is (eq :parent-unavailable (subagent-error-code caught)))
      (is (eq rejection
              (eikonal.harness.native.subagent::parent-unavailable-error-cause caught)))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id))))))

;;; ---------------------------------------------------------------------------
;;; Settlement delivery
;;; ---------------------------------------------------------------------------

(defun settlement-summary-line (child-id subject)
  "The notice's one-line summary naming CHILD-ID with SUBJECT, the original's template."
  (format nil "Background subagent ~a ~a" child-id subject))

(test tells-the-parent-what-the-child-finished-with-without-being-asked
  "A settled child notifies its parent, naming what it finished with."
  (let* ((stack (continuable-stack :script (list (text-response "the answer")
                                                 (text-response "parent ack"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (started (start-continuable ctx parent))
         (child-id (getf started :child-id))
         (notices (settlement-notices parent)))
    (is (= 1 (length notices)))
    (is (equal child-id (getf (first notices) :sender)))
    (is (equal (format nil "~a~%Its closing message:~%the answer"
                       (settlement-summary-line
                        child-id "finished and will do no further work unless you send it more."))
               (getf (first notices) :text)))
    (is (equal (settlement-summary-line
                child-id "finished and will do no further work unless you send it more.")
               (getf (first notices) :summary)))))

(test delivers-settlement-even-when-the-child-already-sent-a-message
  "The runtime account is unconditional, not bookkept by whether the child reported."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (message-id nil))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (setf message-id
              (subagent-runtime-send-message
               (subagents-of ctx) (car box) (agent-id parent)
               (message "an explicit message")
               (list :signal (make-abort-signal)))))
      "the answer")
     (text-response "parent report ack")
     (text-response "parent settlement ack"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (notices (settlement-notices parent)))
      (is (stringp message-id))
      (is (= 1 (length notices)))
      (is (equal child-id (getf (first notices) :sender)))
      (is (eq t (settled-p ctx child-id))))))

(test delivers-the-terminal-reason-when-the-child-never-had-a-chance-to-report
  "A child that ran out of room reports the truncated reason, not success."
  (let* ((stack (continuable-stack
                 :script (list (text-response-with-reason "half an ans" :max-tokens)
                               (text-response "parent ack"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (started (start-continuable ctx parent))
         (child-id (getf started :child-id))
         (notices (settlement-notices parent)))
    (is (= 1 (length notices)))
    (is (equal (format nil "~a~%Its closing message:~%half an ans"
                       (settlement-summary-line
                        child-id "ran out of room before it finished."))
               (getf (first notices) :text)))))

(test tells-the-parent-a-policy-rejected-delivery-was-declined-not-finished
  "A pre-step rejection on the child reports a declined task, not a completion."
  (let* ((stack (continuable-stack :script (list (text-response "parent ack"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; A pre-step rejection on the child discards the claimed prompt.
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (eq (getf payload :agent) parent)
                      (funcall next)
                      (list :kind :reject))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (notices (settlement-notices parent)))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%It left no closing message."
                         (settlement-summary-line child-id "declined the task."))
                 (getf (first notices) :text))))))

(test gives-an-idle-parent-one-ordinary-turn-on-the-notice
  "An idle parent runs exactly one ordinary turn for the settlement notice."
  (let* ((stack (continuable-stack :script (list (text-response "the answer")
                                                 (text-response "parent ack"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (turn-starts '()))
    (context-on ctx 'session/event
                (lambda (session event)
                  (when (and (equal (session-id session) (agent-id parent))
                             (eq :turn/start (event-type event)))
                    (push (getf (event-data event) :turn) turn-starts))))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (count (agent-id parent) (served-requests (stack-adapter stack))
                      :key (lambda (request) (getf request :session-id))
                      :test #'equal)))
      (is (equal '(1) (nreverse turn-starts))))))

(test logs-a-rejected-notice-instead-of-failing-the-childs-teardown
  "A parent that refuses the notice is logged; the child still reports completion."
  (let* ((stack (continuable-stack :script (list (text-response "the answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (ends (recorded-ends ctx)))
    (with-inbox-interceptor
     ((lambda (agent message kind)
        (declare (ignore message kind))
        (when (eq agent parent)
          (error 'simple-error :format-control "parent closed during delivery"))
        nil))
    (capture-logger-warnings ctx)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (eq :completed (subagent-run-end-info-stop-reason (end-info-of ends 1))))
      (is (not (null (warned-about "settlement notice was not delivered"))))))))

(test stays-silent-about-a-child-the-caller-was-told-does-not-exist
  "A start rolled back by a drain owes the parent no settlement account."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (drains '()))
    (context-on ctx 'subagent/start
                (lambda (info)
                  (declare (ignore info))
                  (push (drain-manager ctx) drains)))
    (is (eq :draining
            (refusal-code-of (lambda () (start-continuable ctx parent)))))
    (is (null (settlement-notices parent)))))

(test reports-a-turn-that-failed-before-reaching-its-first-step
  "A step-boundary failure reports the child as failed, not finished."
  (let* ((child-id "fails-at-the-step-boundary")
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; A rejected write at the step boundary ends the turn after it claimed its
    ;; messages and before it entered a step.
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (and (not (eq (getf payload :agent) parent))
                           (>= (getf payload :turn) 2))
                      (error 'simple-error :format-control "ENOSPC: no space left on device")
                      (funcall next))))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (queue-prompt ctx parent child-id (message "second task")))
      "the answer")
     (text-response "parent ack"))
    (let* ((started (start-continuable ctx parent :child-id child-id))
           (notices nil))
      (declare (ignore started))
      (is (eq t (settled-p ctx child-id)))
      ;; The parent must not be told the child finished: the delivery it is still
      ;; waiting on was claimed and then swallowed by the failure.
      (is (not (has-user-text-p (stored-events ctx child-id) "second task")))
      (setf notices (settlement-notices parent))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%Its closing message:~%the answer"
                         (settlement-summary-line child-id "failed before it finished."))
                 (getf (first notices) :text))))))

(test reports-accepted-work-cut-short-before-its-first-step-as-stopped
  "Teardown catching turn 2 before its first step reports stopped, not finished."
  (let* ((child-id "cut-short-at-the-step-boundary")
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; The step-boundary participant holds turn 2 open before its first step,
    ;; which is where teardown cancellation then catches it.  A synchronous port
    ;; acts there: the drain runs from inside that window.
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (and (not (eq (getf payload :agent) parent))
                           (>= (getf payload :turn) 2))
                      (progn
                        (drain-manager ctx)
                        (funcall next))
                      (funcall next))))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        ;; Queued while turn 1 still runs, so turn 2 opens and claims it without
        ;; a second model call.
        (queue-prompt ctx parent child-id (message "second task")))
      "the answer")
     (text-response "parent ack"))
    (let* ((started (start-continuable ctx parent :child-id child-id))
           (notices nil))
      (declare (ignore started))
      (is (eq t (settled-p ctx child-id)))
      (setf notices (settlement-notices parent))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%Its closing message:~%the answer"
                         (settlement-summary-line child-id "was stopped before it finished."))
                 (getf (first notices) :text))))))

(test reports-a-child-stopped-before-it-ever-reached-the-model-as-stopped
  "An epoch that closed no stepped turn still reports stopped, with no output."
  (let* ((child-id "stopped-before-the-model")
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (eq (getf payload :agent) parent)
                      (funcall next)
                      (progn
                        (drain-manager ctx)
                        (funcall next)))))
    (adapter-fallback (stack-adapter stack) (text-response "parent ack"))
    (let* ((started (start-continuable ctx parent :child-id child-id))
           (notices nil))
      (declare (ignore started))
      (is (eq t (settled-p ctx child-id)))
      (setf notices (settlement-notices parent))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%It left no closing message."
                         (settlement-summary-line child-id "was stopped before it finished."))
                 (getf (first notices) :text))))))

(test reports-a-child-an-ancestor-interrupted-before-its-first-step-as-stopped
  "An ancestor interrupt before the first step reports stopped, with no output."
  (let* ((child-id "interrupted-before-the-model")
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (context-on ctx 'agent/pre-step
                (lambda (payload next)
                  (if (eq (getf payload :agent) parent)
                      (funcall next)
                      (progn
                        ;; The shipped interrupt path: nothing about it runs inside
                        ;; the manager, so the child's own log has to say so.
                        (subagent-runtime-interrupt
                         (subagents-of ctx) child-id
                         (list :kind :ancestor :agent parent))
                        (funcall next)))))
    (adapter-fallback (stack-adapter stack) (text-response "parent ack"))
    (let* ((started (start-continuable ctx parent :child-id child-id))
           (notices nil))
      (declare (ignore started))
      (is (eq t (settled-p ctx child-id)))
      (setf notices (settlement-notices parent))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%It left no closing message."
                         (settlement-summary-line child-id "was stopped before it finished."))
                 (getf (first notices) :text))))))

(defun session-has-event-type-p (session type)
  "Whether SESSION's live log records an event of TYPE."
  (not (null (some (lambda (event) (eq type (event-type event)))
                   (coerce (session-events session 0 nil :decode nil) 'list)))))

(defun release-parked-child (ctx child-id)
  "Withdraw CHILD-ID's parked context and ask its watcher to re-check now.

The original's targeted gate release: the held model call finishes and the
settlement watcher observes the freed child exactly when the case says so."
  (let* ((activation (activation-of ctx child-id))
         (agent (and activation
                     (eikonal.harness.native.subagent::activation-agent activation))))
    (when agent
      (dolist (entry (%parked-entries agent))
        (inbox-remove (agent-inbox agent) (message-id entry))))
    (request-settlement-now ctx child-id)))

(test reports-accepted-work-cancelled-before-any-turn-could-open-as-stopped
  "A queued turn cancelled under maintenance reports stopped with turn 1's output."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (list nil))
         (grandchild-id nil))
    (park-parent ctx parent)
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        ;; The child acquires a descendant while its own turn runs, which keeps
        ;; it resident once that turn closes.
        (let ((child (car box)))
          (park-children-on-idle ctx child)
          (setf grandchild-id (getf (start-continuable ctx child) :child-id))))
      "the answer"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (queued nil))
      (is (not (null grandchild-id)))
      (is (eq child (child-agent-of ctx child-id)))
      (agent-run-maintenance
       child
       (lambda (signal)
         (declare (ignore signal))
         ;; A prompt accepted while maintenance holds the idle phase has no turn
         ;; to claim it; the drain then discards it instead of running it.
         (setf queued (queue-prompt ctx parent child-id (message "never runs")))
         (drain-manager ctx)))
      (is (stringp queued))
      (is (eq t (settled-p ctx child-id)))
      (is (not (has-user-text-p (stored-events ctx child-id) "never runs")))
      (let ((notices (settlement-notices parent)))
        (is (= 1 (length notices)))
        (is (equal (format nil "~a~%Its closing message:~%the answer"
                           (settlement-summary-line
                            child-id "was stopped before it finished."))
                   (getf (first notices) :text)))))))

(test withholds-an-outcome-the-harness-could-not-durably-release
  "A handle-disposal failure withholds the answer and reports an error."
  (let* ((stack (continuable-stack :script (list (text-response "the answer")
                                                 (text-response "parent ack"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (inject-handle-disposal-failure ctx child-id "scope unwind failed")
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id)))
      (let ((notices (settlement-notices parent)))
        (is (= 1 (length notices)))
        (is (equal (format nil "~a~%It left no closing message."
                           (settlement-summary-line child-id "failed before it finished."))
                   (getf (first notices) :text)))))))

(test batches-simultaneous-notices-into-one-step-of-a-busy-parent
  "Two notices reaching a running parent wait for one shared step boundary."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-ids '())
         (observed nil)
         (counting nil)
         (turn-starts '()))
    (context-on ctx 'session/event
                (lambda (session event)
                  (when (and counting
                             (equal (session-id session) (agent-id parent))
                             (eq :turn/start (event-type event)))
                    (push (getf (event-data event) :turn) turn-starts))))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        ;; Inside the parent's open step, two children settle and steer their
        ;; notices to the same nearest step boundary.
        (setf child-ids (list (getf (start-continuable ctx parent) :child-id)
                              (getf (start-continuable ctx parent) :child-id)))
        (setf observed (list (length (inbox-next-step (agent-inbox parent)))
                             (length (inbox-next-turn (agent-inbox parent)))))
        (setf counting t))
      "parent works")
     (text-response "first child")
     (text-response "second child")
     (text-response "parent reacts"))
    (agent-followup parent (create-user-message (message "start working")
                                                (list :kind :user)))
    ;; Both notices waited on the same step boundary, never a second turn.
    (is (equal '(2 0) observed))
    (let ((notices (settlement-notices parent)))
      (is (= 2 (length notices)))
      (is (equal (sort (copy-list child-ids) #'string<)
                 (sort (mapcar (lambda (notice) (getf notice :sender)) notices)
                       #'string<))))
    (is (null turn-starts))))

(test holds-a-maintaining-parent-live-until-it-can-read-the-notice
  "Notices delivered while a child maintains are read only after it finishes."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (list nil))
         (first-id nil)
         (second-id nil)
         (still-resident nil))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((middle (car box)))
          (park-children-on-idle ctx middle)
          (setf first-id (getf (start-continuable ctx middle) :child-id))
          (setf second-id (getf (start-continuable ctx middle) :child-id))))
      "outer")
     (text-response "first inner")
     (text-response "second inner")
     (text-response "outer reacts")
     (text-response "root reacts"))
    (let* ((started (start-continuable ctx parent))
           (middle-id (getf started :child-id))
           (middle (child-agent-of ctx middle-id)))
      (is (not (null first-id)))
      (is (not (null second-id)))
      (agent-run-maintenance
       middle
       (lambda (signal)
         (declare (ignore signal))
         (release-parked-child ctx first-id)
         (release-parked-child ctx second-id)
         (setf still-resident (eq middle (child-agent-of ctx middle-id)))))
      (is (eq t still-resident))
      (let ((notices (settlement-notices middle)))
        (is (= 2 (length notices)))
        (is (equal (list first-id second-id)
                   (mapcar (lambda (notice) (getf notice :sender)) notices))))
      (is (eq t (settled-p ctx middle-id))))))

(test delivers-before-releasing-the-ownership-that-lets-the-parent-settle
  "The notice crosses into the parent's inbox while the parent still owns it."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (list nil))
         (inner-id nil)
         (owned-at-delivery nil))
    (park-parent ctx parent)
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((middle (car box)))
          (park-children-on-idle ctx middle)
          (setf inner-id (getf (start-continuable ctx middle) :child-id))))
      "outer")
     (text-response "inner")
     (text-response "outer reacts"))
    (let* ((started (start-continuable ctx parent))
           (middle-id (getf started :child-id))
           (middle (child-agent-of ctx middle-id)))
      (context-on ctx 'agent/inbox/inserted
                  (lambda (payload)
                    (let ((agent (getf payload :agent))
                          (inserted (getf payload :message)))
                      (when (and (eq agent middle)
                                 (eq :subagent-settled
                                     (getf (message-source inserted) :kind)))
                        (setf owned-at-delivery
                              (copy-list
                               (eikonal.harness.native.subagent::activation-owned-children
                                (activation-of ctx middle-id)))))
                      nil)))
      (release-parked-child ctx inner-id)
      ;; Still owned at delivery: the parent is structurally unable to settle in
      ;; the window the notice crosses.
      (is (equal (list inner-id) owned-at-delivery))
      (is (eq t (settled-p ctx middle-id))))))

(test does-not-wake-a-parent-whose-own-teardown-already-began
  "A manager drain under the child's run injects the notice without a turn."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda () (drain-manager ctx))
      "interrupted"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (notices (settlement-notices parent)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length notices)))
      (is (equal (format nil "~a~%It left no closing message."
                         (settlement-summary-line
                          child-id "was stopped before it finished."))
                 (getf (first notices) :text)))
      (is (eq t (session-has-event-type-p (agent-session parent)
                                          :agent/inbox/spliced)))
      (is (null (session-has-event-type-p (agent-session parent) :turn/start)))
      (is (eq :idle (agent-status parent))))))

(test does-not-wake-a-parent-below-a-scoped-teardown-root
  "A scoped drain injects the notice without opening a parent turn."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (subagent-runtime-drain-continuable-descendants (subagents-of ctx)
                                                        (list parent)))
      "interrupted"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (notices (settlement-notices parent)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length notices)))
      (is (null (session-has-event-type-p (agent-session parent) :turn/start))))))

(test records-but-cannot-deliver-a-teardown-notice-once-the-parent-is-disposed-too
  "A notice into a closing parent is durably cancelled unread on disposal."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (agents (context-get ctx +agents-service-name+))
         (handle (agent-registry-create
                  agents ctx
                  (list :session-id "closing-parent"
                        :agent-options (list :provider "mock" :model "mock"))))
         (host (getf handle :agent)))
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (subagent-runtime-drain-continuable-descendants (subagents-of ctx)
                                                        (list host)))
      "interrupted"))
    (let* ((started (start-continuable ctx host))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (settlement-notices host))))
      (funcall (getf handle :dispose))
      (let ((resumed (agent-registry-resume
                      agents ctx
                      (list :resume-session-id "closing-parent"
                            :agent-options (list :provider "mock" :model "mock")))))
        (is (null (settlement-notices (getf resumed :agent))))
        (funcall (getf resumed :dispose)))
      (let* ((persisted (load-stored-session ctx "closing-parent"))
             (spliced (loop for event in (coerce (getf persisted :events) 'list)
                            when (eq :agent/inbox/spliced (event-type event))
                              collect (list (length (getf (event-data event) :inserted))
                                            (or (getf (event-data event) :removed-count) 0)))))
        (is (equal '((1 0) (0 1)) spliced))))))

(test drops-the-notice-without-disturbing-teardown-when-the-parent-is-gone
  "A notice whose parent is already disposed is dropped without a warning."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (agents (context-get ctx +agents-service-name+))
         (handle (agent-registry-create
                  agents ctx
                  (list :session-id "disposable-parent"
                        :agent-options (list :provider "mock" :model "mock"))))
         (host (getf handle :agent))
         (ends (recorded-ends ctx)))
    (capture-logger-warnings ctx)
    (park-children-on-idle ctx host)
    (adapter-fallback (stack-adapter stack) (text-response "answer"))
    (let* ((started (start-continuable ctx host))
           (child-id (getf started :child-id)))
      ;; Dispose the parent, then release the child so its notice has no live
      ;; parent to reach.
      (funcall (getf handle :dispose))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      (is (null (recorded-warnings))))))

;;; ---------------------------------------------------------------------------
;;; Continuable lifecycle observation
;;; ---------------------------------------------------------------------------

(test emits-one-paired-start-end-per-residency-epoch
  "A cold resume is a new epoch with its own paired start/end edges."
  (let* ((stack (continuable-stack :script (list (text-response "first")
                                                 (text-response "second"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (starts (recorded-starts ctx))
         (ends (recorded-ends ctx)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (= 1 (length (recorded ends))))
      ;; A cold resume is a NEW epoch with its own pair.
      (queue-prompt ctx parent child-id (message "again"))
      (is (eq t (settled-p ctx child-id)))
      (is (= 2 (length (recorded ends))))
      (is (= 2 (length (recorded starts))))
      (is (equal (list child-id child-id)
                 (mapcar #'subagent-run-info-id (recorded starts))))
      (is (equal '("spawn" "spawn")
                 (mapcar #'subagent-run-info-provider (recorded starts))))
      ;; Each end pairs its own start's runId.
      (is (equal (mapcar #'subagent-run-info-run-id (recorded starts))
                 (mapcar #'subagent-run-end-info-run-id (recorded ends))))
      (is (equal '(:completed :completed)
                 (mapcar #'subagent-run-end-info-stop-reason (recorded ends)))))))

;;; ---------------------------------------------------------------------------
;;; The continuable public API
;;; ---------------------------------------------------------------------------

(defun module-publishes-p (name)
  "Whether this module exports an external symbol named NAME.

The original reads `subagents[absent]' — a member lookup on the runtime object.
A service's operations here are the external symbols the module publishes, the
runtime's being the `SUBAGENT-RUNTIME-' family, so an absent operation is an
absent external symbol."
  (eq :external (nth-value 1 (find-symbol name :eikonal.harness.native.subagent))))

(test exposes-no-host-authority-residency-query-cancellation-steering-or-report-operation
  "The published runtime carries no host-authority operation, and this seam
registers neither a report nor a steer_subagent tool."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack)))
    (dolist (absent '("SUBAGENT-RUNTIME-ACTIVATION-STATE"
                      "SUBAGENT-RUNTIME-CANCEL"
                      "SUBAGENT-RUNTIME-KILL"
                      "SUBAGENT-RUNTIME-REPORT"
                      "SUBAGENT-RUNTIME-RESUME"
                      "SUBAGENT-RUNTIME-STEER"
                      "SUBAGENT-RUNTIME-STEER-CONTINUABLE"
                      "SUBAGENT-RUNTIME-USER-AUTHORITY"))
      (is (not (module-publishes-p absent))))
    (let ((names (map 'list (lambda (schema) (getf schema :name))
                      (eikonal.harness.native.tools:tool-runtime-schemas
                       (context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))))
      (is (not (member "report" names :test #'string=)))
      (is (not (member "steer_subagent" names :test #'string=))))))

(test keeps-one-shot-runs-free-of-a-steering-capability
  "A one-shot run handle answers its result and its dispose, and nothing to steer."
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    (register runtime (stub-provider (make-stub :name "spawn")))
    (let ((run (subagent-runtime-start
                runtime "spawn"
                (list :prompt (message "one-shot work")
                      :parent (fake-parent)
                      :signal (make-abort-signal)))))
      (is (not (module-publishes-p "SUBAGENT-RUN-STEER")))
      (is (eq :completed
              (subagent-result-stop-reason
               (job-completion-await (subagent-run-result run)))))
      (funcall (subagent-run-dispose run)))))

(test reports-a-caller-signal-abort-before-acceptance-without-delivering
  "An already-aborted caller signal is refused before the message is delivered."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    ;; The parent never spends the script: the case only needs the child's own run.
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (signal (make-abort-signal)))
      ;; The child already ran to completion, so no Activation is resident and a
      ;; fresh delivery cold-resumes: the abort is checked before admission.
      (is (eq t (settled-p ctx child-id)))
      (abort-signal-abort signal "caller gave up")
      (is (eq :cancelled
              (refusal-code-of
               (lambda ()
                 (queue-prompt ctx parent child-id (message "aborted") signal)))))
      (is (not (has-user-text-p (stored-events ctx child-id) "aborted"))))))

(test does-not-cancel-an-accepted-turn-when-the-caller-signal-aborts-afterwards
  "Once a turn is accepted the manager owns it; a later caller abort is inert."
  (let* ((box (list nil))
         (controller (make-abort-signal))
         (accepted nil)
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          ;; Runs inside the child's first model call, where the child is live:
          ;; accept one queued turn, then abandon the caller's signal.
          (setf accepted (queue-prompt ctx parent (agent-id child)
                                       (message "survives") controller))
          (abort-signal-abort controller "caller gave up")))
      "first")
     (text-response "second"))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (stringp accepted))
      (is (eq t (settled-p ctx child-id)))
      (is (has-user-text-p (stored-events ctx child-id) "survives")))))

;;; ---------------------------------------------------------------------------
;;; Continuable errors
;;; ---------------------------------------------------------------------------
;;; The original's 'rejects establishing a child under a parent whose disposal
;;; already began' is its 'draining' arm, which the port already covers with
;;; RETAINS-A-CONTINUABLE-ROOT-WHILE-DRAINING-ONLY-ITS-DESCENDANTS; its 'follows
;;; up on an already-owned running grandchild' is covered by
;;; HOLDS-ONE-OWNERSHIP-EDGE-PER-CHILD-A-FOLLOWUP-UNDER-AN-EXISTING-HOLD-IS-A-NO-OP-RE-HOLD.

(defun open-admission-closure (ctx child-id)
  "Close CHILD-ID's admission transaction without disposing its Activation.

The original's `inbox.close(() => Promise.resolve())': the transaction is open, so
`activation-closing-p' is true, but nothing has been released."
  (eikonal.harness.native.subagent::subagent-inbox-close
   (eikonal.harness.native.subagent::activation-inbox (activation-of ctx child-id))
   (lambda () (settled-completion nil)))
  child-id)

(test rejects-a-duplicate-activation-at-the-agent-registry-collision-boundary
  "A live but unmanaged id is not adopted; the collision stays a refusal."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      ;; Durably publish the epoch before dropping the Activation, so the resume
      ;; reaches the registry collision rather than an unreadable session.
      (session-store-flush (context-get ctx +sessions-service-name+)
                           (agent-session child))
      ;; Drop the Activation without disposing the Agent, leaving the id live but
      ;; unmanaged. Materialization must not adopt it.
      (drop-activation ctx child-id)
      (is (eq :not-resumable
              (refusal-code-of
               (lambda () (queue-prompt ctx parent child-id (message "hello"))))))
      (is (eq child (child-agent-of ctx child-id))))))

(test rejects-a-parent-that-is-no-longer-the-live-registry-entry
  "A stale object carrying the right id is not the live parent and is refused."
  (let* ((stack (continuable-stack :script (list (text-response "first"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (stale (stale-agent parent)))
      (is (not (null (child-agent-of ctx child-id))))
      (is (eq :unauthorized
              (refusal-code-of
               (lambda () (queue-prompt ctx stale child-id (message "stale")))))))))

(test reports-a-failing-branch-after-every-branch-settles-without-pinning-the-rest
  "One failing branch is reported only after every branch settled; logs survive."
  (let* ((stack (continuable-stack :script (list (text-response "child done")
                                                 (text-response "grandchild"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (let* ((grandchild (start-continuable ctx child))
             (grandchild-id (getf grandchild :child-id)))
        ;; Make the grandchild's own handle disposal reject: scope teardown failure
        ;; propagates, unlike a contained `agent/disposed' listener throw.
        (inject-handle-disposal-failure ctx grandchild-id "grandchild reap failed")
        (is (eq :activation-teardown-failed
                (refusal-code-of (lambda () (drain-manager ctx)))))
        ;; The other branch still released, and durable sessions survive.
        (is (null (child-agent-of ctx child-id)))
        (is (equal child-id (getf (stored-meta ctx child-id) :id)))))))

(test rejects-a-new-child-at-admission-when-the-parent-disposal-transaction-is-already-open
  "An already-open parent disposal rejects establishment before any grandchild exists."
  (let* ((stack (continuable-stack :script (list (text-response "parent child")
                                                 (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((outer (start-continuable ctx parent))
           (outer-id (getf outer :child-id))
           (child (child-agent-of ctx outer-id))
           (before (registered-agent-ids ctx)))
      (is (not (null child)))
      ;; The would-be parent's disposal is already open at the entry hold.
      (open-admission-closure ctx outer-id)
      (is (eq :activation-closing
              (refusal-code-of (lambda () (start-continuable ctx child)))))
      (is (equal before (registered-agent-ids ctx))))))

(test rolls-the-transfer-back-when-the-parent-begins-disposal-during-materialization
  "A disposal opened once the grandchild is being created rolls the transfer back."
  (let* ((stack (continuable-stack :script (list (text-response "parent child")
                                                 (text-response "unused"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((outer (start-continuable ctx parent))
           (outer-id (getf outer :child-id))
           (child (child-agent-of ctx outer-id))
           (before (registered-agent-ids ctx))
           (real (fdefinition 'agent-registry-create)))
      (is (not (null child)))
      ;; Open the would-be parent's disposal only once the grandchild's Agent is
      ;; being created: the entry hold has already passed, so the post-transfer
      ;; ownership registration must reject and roll the transfer back.
      (with-replaced-collaborator
          (agent-registry-create
           (lambda (registry owner-ctx options)
             (open-admission-closure ctx outer-id)
             (funcall real registry owner-ctx options)))
        (is (eq :activation-closing
                (refusal-code-of (lambda () (start-continuable ctx child)))))
        (is (equal before (registered-agent-ids ctx)))))))

(test releases-the-parent-hold-when-a-cold-delivery-fails-so-the-parent-can-settle
  "A failed delivery gives back the hold it put on the delivering parent."
  (let* ((stack (continuable-stack :script (list (text-response "child done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (record-created-children ctx parent)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car box)))
      (is (not (null (child-agent-of ctx child-id))))
      ;; The failed delivery to a missing child must give back the hold it put on
      ;; the delivering parent; a leaked hold would pin the parent in `waiting'.
      (is (eq :not-resumable
              (refusal-code-of
               (lambda ()
                 (queue-prompt ctx child "no-such-child" (message "hello"))))))
      (is (not (member "no-such-child"
                       (eikonal.harness.native.subagent::activation-owned-children
                        (activation-of ctx child-id))
                       :test #'equal)))
      (release-all-parked ctx)
      (is (eq t (settled-p ctx child-id))))))

(test reapplies-the-descriptor-model-route-and-reasoning-effort-on-cold-resume
  "The declared route and effort ride the descriptor onto the resumed epoch."
  (let* ((stack (continuable-stack :script (list (text-response "first")
                                                 (text-response "resumed"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (routes '()))
    (context-on ctx 'agent/created
                (lambda (payload)
                  (let ((agent (getf payload :agent)))
                    (unless (eq agent parent)
                      (let ((options (agent-options agent)))
                        (push (list :model (agent-options-model options)
                                    :reasoning-effort (agent-options-reasoning-effort options))
                              routes))))
                  nil))
    (park-parent ctx parent)
    (let* ((started (start-with ctx parent
                                :prompt "routed work"
                                :agent-options (list :provider "mock"
                                                     :model "child-model"
                                                     :reasoning-effort "high")))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (is (eq t (plist-matches-p
                 (event-data-of (stored-events ctx child-id) :subagent/descriptor)
                 (list :agent-provider "mock"
                       :agent-model "child-model"
                       :agent-reasoning-effort "high"))))
      ;; The resumed epoch runs on the declared route, not the parent's.
      (queue-host-prompt ctx parent child-id "again")
      (is (eq t (settled-p ctx child-id)))
      (is (equal '((:model "child-model" :reasoning-effort "high")
                   (:model "child-model" :reasoning-effort "high"))
                 (reverse routes)))
      (is (equal '("high" "high")
                 ;; One header per epoch, each logged under the declared route.
                 (loop for event in (stored-events ctx child-id)
                       when (eq :request/header (event-type event))
                         collect (getf (getf (getf (event-data event) :header)
                                             :config)
                                       :reasoning-effort)))))))

(test unloading-the-manager-drains-its-live-activations
  "Manager unload uses the same drain, so no child outlives its runtime."
  (let* ((stack (continuable-stack :script (list (text-response "child"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null (child-agent-of ctx child-id))))
      (fiber-dispose (stack-runtime stack))
      (is (null (child-agent-of ctx child-id))))))

;;; ---------------------------------------------------------------------------
;;; Interrupting a live continuable child
;;; ---------------------------------------------------------------------------
;;; `SubagentRuntime.interrupt' is the published fire-and-return control call.  The
;;; original holds a model call open with `GatedAdapter' so the target is running
;;; when the call lands; this port's held call is an ACTING-ENTRY, whose thunk runs
;;; inside the target's own model call, and a child that must outlive its turn is
;;; parked at its first idle edge.  A `send-waking' settlement notice to a settled
;;; child's parent is an ordinary wake, so a case whose children settle supplies a
;;; spare script entry for the notice turn and parks the top-level parent.

(defun cancel-entries-for (agent)
  "Every AGENT-CANCEL the current trace recorded for AGENT, oldest first.

Unlike AGENT-CANCELS-OF this keeps repeats, so a case can tell a second signal
from the first."
  (let ((id (if (typep agent 'agent) (agent-id agent) agent)))
    (remove-if-not (lambda (entry) (equal (agent-id (first entry)) id))
                   (cancel-trace-entries))))

(defun first-cancel-cause (agent)
  "The cause of AGENT's oldest recorded cancel, or NIL."
  (second (first (agent-cancels-of agent))))

(defun first-cancel-options (agent)
  "The options of AGENT's oldest recorded cancel, or NIL."
  (third (first (agent-cancels-of agent))))

(defun turn-end-reasons (events)
  "Every `turn/end' reason kind in EVENTS, in order."
  (loop for event in events
        when (eq :turn/end (event-type event))
          collect (getf (getf (event-data event) :reason) :kind)))

(test interrupt-aborts-the-current-turn-parks-accepted-follow-ups-and-settles-after-a-direct-agent-followup
  "An interrupt ends the open turn, leaves accepted work parked, and hands the
child back to its host through Agent directly."
  (let* ((box (list nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let* ((child (car box))
               (child-id (agent-id child)))
          (queue-prompt ctx parent child-id (message "parked B"))
          (queue-prompt ctx parent child-id (message "parked C"))
          (subagent-runtime-interrupt
           (subagents-of ctx) child-id
           (list :kind :user :parent-session-id (agent-id parent)))))
      "first")
     (text-response "second")
     (text-response "third")
     (text-response "fourth"))
    (let ((adapter (stack-adapter stack)))
      (with-cancel-trace
        (let* ((started (start-continuable ctx parent))
               (child-id (getf started :child-id))
               (child (car box)))
          ;; Cancellation is cooperative, so the one held model call is the whole
          ;; episode: no second request follows the abort.
          (is (= 1 (length (served-requests adapter))))
          (is (= 2 (length (coerce (inbox-next-turn (agent-inbox child)) 'list))))
          (is (eq :idle (agent-status child)))
          (is (eq child (child-agent-of ctx child-id)))
          (is (equal (list :kind :user) (first-cancel-cause child)))
          (is (equal (list :keep-inbox t) (first-cancel-options child)))
          ;; A host can wake a resident child through Agent directly; the parked
          ;; items still run before the new message in the existing FIFO order.
          (agent-followup child (create-user-message (message "waking D")
                                                     (list :kind :user)))
          (is (eq t (settled-p ctx child-id)))
          (let ((events (stored-events ctx child-id)))
            (is (equal '("child task" "parked B" "parked C" "waking D")
                       (user-texts events)))
            (is (equal '(:aborted :completed :completed :completed)
                       (turn-end-reasons events)))))))))

(test interrupt-touches-only-the-target-while-its-resident-descendant-keeps-running
  "A published descendant is neither signalled nor torn down with its parent."
  (let* ((box (list nil))
         (child-holder (list nil))
         (grandchild-id nil)
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (setf (car child-holder) (car box))
        (setf grandchild-id
              (getf (start-continuable ctx (car child-holder)) :child-id)))
      "child")
     (acting-entry
      (lambda ()
        ;; The grandchild's own model call is the window: its parent, the target,
        ;; is running one frame up, and the descendant keeps its turn open.
        (subagent-runtime-interrupt
         (subagents-of ctx) (agent-id (car child-holder))
         (list :kind :user :parent-session-id (agent-id parent))))
      "grandchild")
     (text-response "notice one")
     (text-response "notice two"))
    (with-cancel-trace
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id))
             (child (child-agent-of ctx child-id))
             (grandchild (child-agent-of ctx grandchild-id)))
        (is (not (null grandchild-id)))
        (is (equal (list :kind :user) (first-cancel-cause child)))
        (is (null (agent-cancels-of grandchild)))
        (is (eq child (child-agent-of ctx child-id)))
        (is (eq grandchild (child-agent-of ctx grandchild-id)))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx grandchild-id)))
        (is (eq t (settled-p ctx child-id)))
        (is (equal '(:completed)
                   (turn-end-reasons (stored-events ctx grandchild-id))))))))

(test authorizes-the-human-address-against-the-live-targets-durable-direct-parent
  "The user authority must name the target's durable direct parent."
  (let* ((box (list nil))
         (probe (list :refused nil :cancels-after-refusal nil))
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (acting-entry
      (lambda ()
        (let ((child (car box)))
          (setf (getf probe :refused)
                (signalled-with
                 "belongs to another parent session"
                 (lambda ()
                   (subagent-runtime-interrupt
                    (subagents-of ctx) (agent-id child)
                    (list :kind :user :parent-session-id "stranger")))))
          (setf (getf probe :cancels-after-refusal)
                (length (agent-cancels-of child)))
          (subagent-runtime-interrupt
           (subagents-of ctx) (agent-id child)
           (list :kind :user :parent-session-id (agent-id parent)))))
      "working"))
    (with-cancel-trace
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id))
             (child (car box)))
        (is (eq t (getf probe :refused)))
        (is (zerop (getf probe :cancels-after-refusal)))
        (is (equal (list :kind :user) (first-cancel-cause child)))
        (is (equal (list :keep-inbox t) (first-cancel-options child)))
        (is (eq t (settled-p ctx child-id)))))))

(test lets-a-deep-exact-live-ancestor-interrupt-its-descendant-with-the-parent-cause
  "The ancestor authority covers both the immediate and a deep descendant."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (text-response "child")
     (text-response "grandchild")
     (text-response "notice one")
     (text-response "notice two"))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id))
           (grandchild-start (start-continuable ctx child))
           (grandchild-id (getf grandchild-start :child-id))
           (grandchild (child-agent-of ctx grandchild-id)))
      (is (not (null child)))
      (is (not (null grandchild)))
      (with-cancel-trace
        ;; Deep ancestor: the top-level parent interrupts the grandchild.
        (subagent-runtime-interrupt (subagents-of ctx) grandchild-id
                                    (list :kind :ancestor :agent parent))
        (is (equal (list :kind :parent) (first-cancel-cause grandchild)))
        (is (equal (list :keep-inbox t) (first-cancel-options grandchild)))
        ;; Direct ancestor: the same authority kind covers the immediate parent.
        (subagent-runtime-interrupt (subagents-of ctx) child-id
                                    (list :kind :ancestor :agent parent))
        (is (equal (list :kind :parent) (first-cancel-cause child)))
        (is (equal (list :keep-inbox t) (first-cancel-options child)))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx grandchild-id)))
        (is (eq t (settled-p ctx child-id)))))))

(test rejects-self-sibling-stale-and-unrelated-ancestor-callers-without-touching-the-target
  "Every caller outside the exact live lineage is refused before any signal."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (with-cancel-trace
      (let* ((target-start (start-continuable ctx parent))
             (target-id (getf target-start :child-id))
             (target (child-agent-of ctx target-id))
             (sibling-start (start-continuable ctx parent))
             (sibling-id (getf sibling-start :child-id))
             (sibling (child-agent-of ctx sibling-id))
             (stranger (create-root ctx "stranger"))
             (stale (stale-agent parent)))
        (is (signalled-with
             "cannot interrupt itself"
             (lambda ()
               (subagent-runtime-interrupt (subagents-of ctx) target-id
                                           (list :kind :ancestor :agent target)))))
        (is (signalled-with
             "not a live descendant"
             (lambda ()
               (subagent-runtime-interrupt (subagents-of ctx) target-id
                                           (list :kind :ancestor :agent sibling)))))
        (is (signalled-with
             "not a live descendant"
             (lambda ()
               (subagent-runtime-interrupt (subagents-of ctx) target-id
                                           (list :kind :ancestor :agent stranger)))))
        (is (signalled-with
             "exact live ancestor"
             (lambda ()
               (subagent-runtime-interrupt (subagents-of ctx) target-id
                                           (list :kind :ancestor :agent stale)))))
        ;; A stale caller is rejected before target lookup, even for an absent id.
        (is (signalled-with
             "exact live ancestor"
             (lambda ()
               (subagent-runtime-interrupt (subagents-of ctx) "missing"
                                           (list :kind :ancestor :agent stale)))))
        (is (null (agent-cancels-of target)))
        (release-all-parked ctx)
        (is (eq t (settled-p ctx target-id)))
        (is (eq t (settled-p ctx sibling-id)))))))

(test accepts-absent-and-one-shot-ids-as-no-ops-without-touching-the-one-shot-agent
  "A registry that never held the id answers a no-op under either authority."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (agents (context-get ctx +agents-service-name+))
         (real-create (fdefinition 'agent-registry-create)))
    (park-parent ctx parent)
    (subagent-runtime-interrupt (subagents-of ctx) "missing"
                                (list :kind :user :parent-session-id (agent-id parent)))
    (subagent-runtime-interrupt (subagents-of ctx) "missing"
                                (list :kind :ancestor :agent parent))
    ;; The in-process one-shot driver is a separate package this port does not
    ;; carry, so this provider publishes the same live Agent the run would hold.
    (subagent-runtime-register-provider
     (subagents-of ctx)
     (make-subagent-provider
      :name "one-shot-agent"
      :capabilities +no-caps+
      :inherits-parent-context nil
      :start (lambda (request)
               (declare (ignore request))
               (let ((handle
                       (funcall real-create
                                agents ctx
                                (list :session-id "one-shot-intermediate"
                                      :parent-agent parent
                                      :meta (eikonal.harness.native.subagent::child-session-meta
                                             parent 1 nil)
                                      :agent-options (list :provider "mock" :model "mock")))))
                 (make-subagent-run
                  :run-id "one-shot-intermediate"
                  :local-agent (getf handle :agent)
                  :result (settled-completion
                           (make-subagent-result :output (vector)
                                                 :stop-reason :completed))
                  :dispose (lambda () (funcall (getf handle :dispose))))))))
    (let* ((run (subagent-runtime-start
                 (subagents-of ctx) "one-shot-agent"
                 (list :label "one-shot work"
                       :prompt (message "one-shot work")
                       :parent parent
                       :signal (make-abort-signal))))
           (one-shot (subagent-run-local-agent run)))
      (is (not (null one-shot)))
      (with-cancel-trace
        (subagent-runtime-interrupt (subagents-of ctx) (subagent-run-run-id run)
                                    (list :kind :user :parent-session-id (agent-id parent)))
        (subagent-runtime-interrupt (subagents-of ctx) (subagent-run-run-id run)
                                    (list :kind :ancestor :agent parent))
        (is (null (agent-cancels-of one-shot))))
      (is (eq :completed
              (subagent-result-stop-reason
               (job-completion-await (subagent-run-result run)))))
      (funcall (subagent-run-dispose run)))))

(test accepts-an-interrupt-after-natural-completion
  "A settled child leaves no Activation, so both authorities are no-ops."
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      (subagent-runtime-interrupt (subagents-of ctx) child-id
                                  (list :kind :user :parent-session-id (agent-id parent)))
      (subagent-runtime-interrupt (subagents-of ctx) child-id
                                  (list :kind :ancestor :agent parent))
      (is (eq t (settled-p ctx child-id))))))

(test accepts-an-interrupt-that-lost-the-race-with-disposal-without-signalling-twice
  "An interrupt after the scoped teardown took the target adds no second signal."
  (let* ((stack (continuable-stack :script (list (text-response "working"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (child-agent-of ctx child-id)))
      (is (not (null child)))
      (with-cancel-trace
        ;; Scoped teardown opens the disposal transaction synchronously and issues
        ;; its own whole-Activation cancel before this call returns.
        (subagent-runtime-drain-continuable-descendants (subagents-of ctx) (list parent))
        (let ((after-drain (cancel-entries-for child)))
          (is (plusp (length after-drain)))
          ;; Interrupt after the cutoff: accepted no-op, no second signal.
          (subagent-runtime-interrupt (subagents-of ctx) child-id
                                      (list :kind :user :parent-session-id (agent-id parent)))
          (is (= (length after-drain) (length (cancel-entries-for child))))
          ;; The teardown's own causes are what the trace holds: never a :user one.
          (is (zerop (count :user (cancel-entries-for child)
                            :key (lambda (entry) (getf (second entry) :kind)))))))
      (is (eq t (settled-p ctx child-id))))))

;;; ---------------------------------------------------------------------------
;;; Continuable child runners (HN1.5.5)
;;; ---------------------------------------------------------------------------

(test a-continuable-child-runs-its-turn-on-its-own-runner
  "The child's model call is driven by its own runner thread, not the caller's."
  (let* ((stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (box (list nil))
         (observed-thread nil)
         (observed-runner nil))
    (watch-created-children ctx parent box)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (lambda (options)
       (declare (ignore options))
       (let ((child (car box)))
         (setf observed-thread (eikonal.harness.threads:current-thread)
               observed-runner
               (eikonal.harness.native.agent-loop:find-agent-runner child)))
       (text-response "child answer")))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (not (null observed-runner)))
      (is (not (eq observed-thread (eikonal.harness.threads:current-thread))))
      (is (eq observed-thread
              (eikonal.harness.native.agent-loop:agent-runner-thread
               observed-runner)))
      (is (eq t (settled-p ctx child-id))))))

(test a-continuable-child-is-steerable-from-another-thread
  "A steer submitted from another thread reaches the running child's next step."
  (let* ((started-gate
           (eikonal.harness.threads:make-semaphore :name "continuation steer started"))
         (release-gate
           (eikonal.harness.threads:make-semaphore :name "continuation steer release"))
         (box (list nil))
         (steered nil)
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (lambda (options)
       (declare (ignore options))
       (eikonal.harness.threads:signal-semaphore started-gate)
       (eikonal.harness.threads:wait-on-semaphore release-gate :timeout 5)
       (text-response "first answer"))
     (text-response "after steer"))
    (let ((steerer
            (eikonal.harness.threads:make-thread
             (lambda ()
               (eikonal.harness.threads:wait-on-semaphore started-gate :timeout 5)
               (agent-steer (car box)
                            (create-user-message (message "steered from another thread")
                                                 (list :kind :user)))
               (setf steered t)
               (eikonal.harness.threads:signal-semaphore release-gate))
             :name "continuation steerer")))
      (unwind-protect
           (let* ((started (start-continuable ctx parent))
                  (child-id (getf started :child-id)))
             (eikonal.harness.threads:join-thread steerer :timeout 5)
             (is (eq t steered))
             (is (= 2 (length (served-requests (stack-adapter stack)))))
             (is (equal '("child task" "steered from another thread")
                        (user-texts (stored-events ctx child-id))))
             (is (equal '(:completed)
                        (turn-end-reasons (stored-events ctx child-id))))
             (is (eq t (settled-p ctx child-id))))
        (eikonal.harness.threads:signal-semaphore release-gate)
        (eikonal.harness.threads:join-thread steerer :timeout 5)))))

(test a-running-continuable-child-is-interruptible-from-another-thread
  "An interrupt from another thread aborts the child's running turn."
  (let* ((started-gate
           (eikonal.harness.threads:make-semaphore :name "continuation interrupt started"))
         (release-gate
           (eikonal.harness.threads:make-semaphore :name "continuation interrupt release"))
         (box (list nil))
         (interrupted nil)
         (stack (continuable-stack :script '()))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (watch-created-children ctx parent box)
    (park-parent ctx parent)
    (adapter-fallback
     (stack-adapter stack)
     (lambda (options)
       (declare (ignore options))
       (eikonal.harness.threads:signal-semaphore started-gate)
       (eikonal.harness.threads:wait-on-semaphore release-gate :timeout 5)
       (text-response "too late")))
    (let ((interrupter
            (eikonal.harness.threads:make-thread
             (lambda ()
               (eikonal.harness.threads:wait-on-semaphore started-gate :timeout 5)
               (subagent-runtime-interrupt
                (subagents-of ctx) (agent-id (car box))
                (list :kind :user :parent-session-id (agent-id parent)))
               (setf interrupted t)
               (eikonal.harness.threads:signal-semaphore release-gate))
             :name "continuation interrupter")))
      (unwind-protect
           (let* ((started (start-continuable ctx parent))
                  (child-id (getf started :child-id)))
             (eikonal.harness.threads:join-thread interrupter :timeout 5)
             (is (eq t interrupted))
             (is (eq t (settled-p ctx child-id)))
             (is (equal '(:aborted)
                        (turn-end-reasons (stored-events ctx child-id)))))
        (eikonal.harness.threads:signal-semaphore release-gate)
        (eikonal.harness.threads:join-thread interrupter :timeout 5)))))

(test concurrent-children-share-the-activation-registry-safely
  "Several children materialize and settle from different threads without losing entries or slots."
  (let* ((count 4)
         (stack (continuable-stack
                 :script (loop repeat count collect (text-response "child answer"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (lock (eikonal.harness.threads:make-mutex
                :name "concurrent continuable results"))
         (ids '())
         (failures '())
         (threads '()))
    (park-parent ctx parent)
    ;; A parent runner serializes the settlement notices the children's runners
    ;; deliver to the common parent.
    (eikonal.harness.native.agent-loop:ensure-agent-runner parent)
    (unwind-protect
         (progn
           (setf threads
                 (loop for index below count
                       collect (eikonal.harness.threads:make-thread
                                (lambda ()
                                  (handler-case
                                      (let ((child-id
                                              (getf (start-continuable ctx parent)
                                                    :child-id)))
                                        (eikonal.harness.threads:with-mutex (lock)
                                          (push child-id ids)))
                                    (error (condition)
                                      (eikonal.harness.threads:with-mutex (lock)
                                        (push condition failures)))))
                                :name (format nil "continuable starter ~d" index))))
           (dolist (thread threads)
             (eikonal.harness.threads:join-thread thread :timeout 20))
           (is (null failures))
           (is (= count (length ids)))
           (is (= count (length (remove-duplicates ids :test #'equal))))
           (is (every (lambda (id) (settled-p ctx id)) ids))
           (is (null (all-activations ctx)))
           (is (zerop (eikonal.harness.native.subagent::activation-pool-count
                       (eikonal.harness.native.subagent::root-pool
                        (activations-of ctx) parent)))))
      (let ((runner (eikonal.harness.native.agent-loop:find-agent-runner parent)))
        (when runner
          (eikonal.harness.native.agent-loop:agent-runner-stop runner :wait nil))))))

(test a-child-closed-from-two-threads-tears-down-once
  "Concurrent close requests share one memoized teardown."
  (let* ((stack (continuable-stack :script (list (text-response "child"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (lock (eikonal.harness.threads:make-mutex :name "concurrent close count"))
         (disposals 0))
    (park-children-on-idle ctx parent)
    (park-parent ctx parent)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (activation (activation-of ctx child-id))
           (handle (eikonal.harness.native.subagent::activation-handle activation))
           (real (getf handle :dispose)))
      (setf (getf handle :dispose)
            (lambda ()
              (eikonal.harness.threads:with-mutex (lock)
                (incf disposals))
              (funcall real)))
      (let ((threads
              (loop repeat 2
                    collect (eikonal.harness.threads:make-thread
                             (lambda ()
                               (eikonal.harness.native.subagent::dispose-activation
                                (activations-of ctx) activation))
                             :name "continuable closer"))))
        (dolist (thread threads)
          (eikonal.harness.threads:join-thread thread :timeout 20))
        (is (= 1 disposals))
        (is (eq t (settled-p ctx child-id)))))))

;;; END-OF-FILE-MARKER
