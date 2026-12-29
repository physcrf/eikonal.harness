;;;; request-reconstruction.lisp --- every request is a pure function of the log
;;;;
;;;; One test per upstream `it' in `request-reconstruction.spec.ts'.  The claim is
;;;; loop-level reconstructability: the messages a request carries derive at the
;;;; step/start boundary, the header is the latest request/header snapshot, and a
;;;; request append-extends its predecessor unless a logged compaction replacement
;;;; or a header change explains the difference.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   No `waitForIdle'
;;;;     `followup' drives its turn to the end before it answers, so a case reads
;;;;     the log and the served requests as soon as the send returns.
;;;;
;;;;   Three cases have no counterpart here
;;;;     "a mutation attempt on the frozen request content throws into the step",
;;;;     "a delegating listener cannot mutate the seed through next()", and
;;;;     "aborts a blocked reasoning lookup before quiescent disposal completes"
;;;;     are all about `Object.freeze' or about a resolution that can be held open
;;;;     across a disposal.  `deep-freeze' is the identity function in this port,
;;;;     so request content cannot be frozen and no listener can be caught
;;;;     mutating it; and disposal here is not concurrent with a step, so there is
;;;;     no interval in which a lookup is still waiting when the owner lets go.
;;;;
;;;;   The hot-reload case swaps its registration from inside resolution
;;;;     The original holds a deferred `resolveModel' open, disposes the first
;;;;     registration, installs a second adapter, and only then lets the first
;;;;     answer.  The start of resolution is the only instant a synchronous port
;;;;     can act on, so here the first adapter's own `adapter-resolve-model'
;;;;     method performs the swap before it answers.  What the case observes is
;;;;     unchanged: the first adapter serves the one request, the second serves
;;;;     none, and the logged header carries the first adapter's reasoning effort.
;;;;
;;;;   `it.each' is a `dolist'
;;;;     The two failures the original iterates through one `it.each' are two
;;;;     iterations of one test here, which is how the other suites fold it.
;;;;
;;;;   The inject case scripts a spare reply
;;;;     A staged message opens its own step here, so the injected context's own
;;;;     request comes before the next send's; the original's second `send' then
;;;;     needs one more reply than its script holds.  The assertions and which
;;;;     request each reads are the original's.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; The served requests
;;; ---------------------------------------------------------------------------

(defun served-requests (adapter)
  "The requests ADAPTER served, oldest first.

The adapter pushes each request as it serves it, so the oldest is last."
  (reverse (mock-adapter-requests adapter)))

(defun nth-request (adapter index)
  "The INDEXth request ADAPTER served, counting from zero."
  (nth index (served-requests adapter)))

(defun request-messages (request)
  "REQUEST's message vector, as a list."
  (coerce (getf request :messages) 'list))

(defun request-field (adapter key)
  "KEY of every request ADAPTER served, oldest first."
  (mapcar (lambda (request) (getf request key)) (served-requests adapter)))

;;; ---------------------------------------------------------------------------
;;; Reading the log
;;; ---------------------------------------------------------------------------

(defun header-events (session)
  "SESSION's request/header events, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :request/header) collect event))

(defun header-reasons (session)
  "The reason every request/header SESSION logged was opened with, in order."
  (mapcar (lambda (event) (getf (event-data event) :reason)) (header-events session)))

(defun header-snapshots (session)
  "Each request/header SESSION logged as a `(reason starts-series)' pair."
  (mapcar (lambda (event)
            (let ((data (event-data event)))
              (list (getf data :reason) (getf data :starts-series))))
          (header-events session)))

(defun header-configs (session)
  "The call configuration of each request/header SESSION logged, oldest first."
  (mapcar (lambda (event) (getf (getf (event-data event) :header) :config))
          (header-events session)))

(defun header-config-field (session key)
  "KEY of each logged request/header configuration, oldest first."
  (mapcar (lambda (config) (getf config key)) (header-configs session)))

(defun last-header-config (session)
  "The configuration the last request/header SESSION logged carries, or NIL."
  (car (last (header-configs session))))

(defun header-defaults (session)
  "The adapter-default record of each request/header SESSION logged, oldest first."
  (mapcar (lambda (event) (getf (getf (event-data event) :header) :adapter-defaults))
          (header-events session)))

(defun system-events (session)
  "SESSION's system/message events, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :system/message) collect event))

(defun context-records (session)
  "SESSION's request/context events, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :request/context) collect event))

;;; ---------------------------------------------------------------------------
;;; Assertions the cases share
;;; ---------------------------------------------------------------------------

(defun prefix-extension-p (previous current)
  "Whether CURRENT strictly append-extends PREVIOUS on the same tools.

A request that only grew has no `:system' of its own, because the system prompt
travels as the history's leading message."
  (let ((before (getf previous :messages))
        (after (getf current :messages)))
    (and (> (length after) (length before))
         (same (subseq after 0 (length before)) before)
         (null (getf current :system))
         (same (getf current :tools) (getf previous :tools)))))

(defun carries-text-p (message needle)
  "Whether MESSAGE carries a text block whose text holds NEEDLE."
  (some (lambda (block)
          (and (eq (getf block :type) :text)
               (contains needle (getf block :text))))
        (coerce (message-content message) 'list)))

(defun request-carries-text-p (request needle)
  "Whether any message REQUEST carries holds NEEDLE in a text block."
  (some (lambda (message) (carries-text-p message needle))
        (request-messages request)))

;;; ---------------------------------------------------------------------------
;;; Mounting the loop
;;; ---------------------------------------------------------------------------

(defun harness.routes (&rest routes)
  "A context with the seven deployments and ROUTES registered on it.

ROUTES are `(provider adapter)' pairs, as the original's `harnessRoutes' takes."
  (let ((ctx (plugin-ctx :system-prompt-config (list :persona-prefix "stable base"))))
    (dolist (route routes)
      (llm-register-adapter ctx (list (first route)) (second route)))
    ctx))

(defun reconstruction-harness (adapter)
  "The original's `harness': the seven deployments and ADAPTER on the mock route.

Named apart from the properties suite's own HARNESS, which mounts a different
thing."
  (harness.routes (list "mock" adapter)))

(defun create-agent (ctx id &optional options)
  "One agent created through the plugin's factory, on the mock route by default."
  (agent-loop-create (loop-service ctx) id
                     (apply #'plist-merge (list :provider "mock" :model "mock") options)))

(defun seeded-agent (ctx id seed model)
  "One agent over a session seeded with SEED, the resume and fork path.

The original builds this through `agents.create' with a session id, a seed, and
`agentOptions'; this is that call, answering the live agent."
  (getf (agent-registry-create (agent-registry-of ctx) ctx
                               (list :session-id id
                                     :seed seed
                                     :agent-options (list :provider "mock" :model model)))
        :agent))

(defun add-prompt-section (ctx name text)
  "Register an ordered prompt section, answering its disposer."
  (system-prompt-section (context-get ctx +system-prompt-service-name+) ctx
                         (list :name name :order 2 :text text)))

(defun register-echo (ctx)
  "Register the `echo' content tool these cases call."
  (tool-runtime-register
   (tools-of ctx) ctx
   (define-content-tool-fixture
     (list :name "echo"
           :description "echo back"
           :parameters (list "text" (list "type" "string"))
           :execute (lambda (args exec)
                      (declare (ignore exec))
                      (vector (list :type :text
                                    :text (format nil "echo: ~a" (field args "text")))))))))

;;; ---------------------------------------------------------------------------
;;; Adapters the route metadata cases declare
;;; ---------------------------------------------------------------------------
;;; The original's anonymous `class extends MockAdapter' subclasses, one per case
;;; that needs to answer differently about its route.  Each override is a class
;;; here because a Common Lisp method belongs to one.

(defclass rotating-mock-adapter (route-mock-adapter)
  ((rotate :initarg :rotate :initform nil :accessor rotating-adapter-rotate))
  (:documentation
   "An adapter that swaps its own registration while it resolves the route.

The original reaches the same instant with a deferred promise: resolution begins,
its caller disposes the registration and installs a replacement, and only then
does resolution answer.  A synchronous port has no such interval, so the swap is
the first thing the resolution method does."))

(defmethod adapter-resolve-model ((adapter rotating-mock-adapter) provider model
                                  &optional signal)
  (let ((rotate (rotating-adapter-rotate adapter)))
    (when rotate
      (setf (rotating-adapter-rotate adapter) nil)
      (funcall rotate)))
  (call-next-method adapter provider model signal))

(defun rotating-adapter (script reasoning rotate)
  "One adapter that runs ROTATE, once, as its route resolution begins."
  (make-instance 'rotating-mock-adapter
                 :script script :reasoning reasoning :rotate rotate))

(defclass refusing-mock-adapter (route-mock-adapter)
  ((failure :initarg :failure :reader refusing-adapter-failure))
  (:documentation
   "An adapter whose exact-model lookup fails, with FAILURE as what it raises."))

(defmethod adapter-resolve-model ((adapter refusing-mock-adapter) provider model
                                  &optional signal)
  (declare (ignore provider model signal))
  (error (refusing-adapter-failure adapter)))

(defun refusing-adapter (failure)
  "One adapter refusing every exact-model lookup with FAILURE."
  (make-instance 'refusing-mock-adapter :script '() :failure failure))

(defclass capacity-mock-adapter (route-mock-adapter)
  ((windows :initarg :windows :reader capacity-adapter-windows))
  (:documentation
   "An adapter advertising a per-model capacity, keyed by model id.

A model the adapter says nothing about is one it advertises no capacity for,
which is what the case that clears a previous capacity turns on."))

(defmethod adapter-resolve-model ((adapter capacity-mock-adapter) provider model
                                 &optional signal)
  (declare (ignore signal))
  (let ((window (cdr (assoc model (capacity-adapter-windows adapter) :test #'equal))))
    (list* :provider provider :id model :name model
           (when window (list :context (list :context-window window))))))

(defun capacity-adapter (windows script)
  "One scripted adapter advertising WINDOWS, an alist of model id to capacity."
  (make-instance 'capacity-mock-adapter
                 :script script
                 :windows (loop for (model . window) in windows
                                collect (cons model window))))

;;; ---------------------------------------------------------------------------
;;; Request stability across the loop
;;; ---------------------------------------------------------------------------

(test each-step-request-within-a-turn-append-extends-the-previous
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "echo" '(:text "one")
                                                                   "first")
                                               (tool-call-response "c2" "echo" '(:text "two")
                                                                   "second")
                                               (text-response "done"))))
         (ctx (reconstruction-harness adapter)))
    (register-echo ctx)
    (let ((agent (create-agent ctx "a1")))
      (agent-followup agent (user-text "go"))
      (let ((requests (served-requests adapter)))
        (is (= 3 (length requests)))
        (is (prefix-extension-p (first requests) (second requests)))
        (is (prefix-extension-p (second requests) (third requests))))
      ;; One anchoring header snapshot; nothing changed, so nothing else is logged.
      (is (= 1 (length (header-events (agent-session agent)))))
      (is (same '(:initial) (header-reasons (agent-session agent)))))))

(test a-later-turn-append-extends-the-previous-turn
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (= 2 (length (served-requests adapter))))
    (is (prefix-extension-p (nth-request adapter 0) (nth-request adapter 1)))
    (is (same '(:initial) (header-reasons (agent-session agent))))))

(test starts-a-new-request-series-only-when-the-admitted-step-explicitly-asks
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (let ((decision (funcall next)))
                    (if (and (eq (getf decision :kind) :enter)
                             (eql 2 (getf payload :turn)))
                        (plist-merge decision :starts-request-series t)
                        decision))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second series"))
    (is (prefix-extension-p (nth-request adapter 0) (nth-request adapter 1)))
    (is (same '(:initial :series) (header-reasons (agent-session agent))))))

(test retains-the-explicit-series-boundary-when-the-request-also-changes-its-header
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (let ((decision (funcall next)))
                    (if (and (eq (getf decision :kind) :enter)
                             (eql 2 (getf payload :turn)))
                        (plist-merge decision :starts-request-series t)
                        decision))))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (let ((config (funcall next)))
                    (if (eql 2 (getf payload :turn))
                        (plist-merge config :max-tokens 1024)
                        config))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second series"))
    (is (prefix-extension-p (nth-request adapter 0) (nth-request adapter 1)))
    (is (same '((:initial nil) (:change t))
              (header-snapshots (agent-session agent))))))

(test keeps-the-series-declaration-when-an-outer-listener-rebuilds-the-enter-decision
  ;; The context-appending wrapper of the tool-cordis and session-reference shape:
  ;; it rebuilds the downstream decision, so it must keep the fields it does not
  ;; own — a bare `(:kind :enter :messages …)' would drop the series.
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore payload))
                  (let ((decision (funcall next)))
                    (if (eq (getf decision :kind) :reject)
                        decision
                        (plist-merge decision
                                     :messages
                                     (concatenate
                                      'vector (getf decision :messages)
                                      (vector (create-user-message
                                               (vector (list :type :text
                                                             :text "appended reference context"))
                                               (list :kind :plugin
                                                     :plugin "outer-wrapper"))))))))
                :prepend t)
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (let ((decision (funcall next)))
                    (if (and (eq (getf decision :kind) :enter)
                             (eql 2 (getf payload :turn)))
                        (plist-merge decision :starts-request-series t)
                        decision))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second series"))
    (is (prefix-extension-p (nth-request adapter 0) (nth-request adapter 1)))
    (is (same '(:initial :series) (header-reasons (agent-session agent))))))

(test logs-adapter-defaults-supports-per-turn-effort-changes-and-restores-the-value
  (let* ((reasoning (efforts "high" '("high" "High") '("max" "Max")))
         (adapter (route-adapter (list (text-response "one") (text-response "two"))
                                 :reasoning reasoning))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "effort")))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (let ((config (funcall next)))
                    (if (eql 2 (getf payload :turn))
                        (plist-merge config :reasoning-effort "max")
                        config))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (same '("high" "max") (request-field adapter :reasoning-effort)))
    (is (same '("high" "max") (header-config-field (agent-session agent) :reasoning-effort)))
    ;; The first header records that the adapter, not the caller, chose the effort;
    ;; the second records the caller's own choice, which is why a resume restores
    ;; it for that exact model and re-resolves the default for any other.
    (is (same (list (list :reasoning-effort t) nil)
              (header-defaults (agent-session agent))))
    (is (same '(:initial :change) (header-reasons (agent-session agent))))
    (dolist (row '(("mock" "max") ("replacement" "high")))
      (let* ((model (first row))
             (effort (second row))
             (resumed-adapter (route-adapter (list (text-response "resumed"))
                                             :reasoning reasoning))
             (resumed-ctx (reconstruction-harness resumed-adapter))
             (resumed (seeded-agent resumed-ctx (format nil "effort-~a" model)
                                    (session-events (agent-session agent) 0 nil :decode nil) model)))
        (agent-followup resumed (user-text "resumed"))
        (is (equal model (getf (nth-request resumed-adapter 0) :model)))
        (is (equal effort (getf (nth-request resumed-adapter 0) :reasoning-effort)))
        (is (equal effort (getf (last-header-config (agent-session resumed))
                                :reasoning-effort)))
        (is (same '(:resume)
                  (last (header-reasons (agent-session resumed)))))))))

(test logs-an-adapter-owned-max-tokens-default-before-dispatch
  (let* ((adapter (route-adapter (list (text-response "bounded"))
                                 :default-max-tokens 256000))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "adapter-max-tokens")))
    (agent-followup agent (user-text "use the adapter output limit"))
    (is (eql 256000 (getf (nth-request adapter 0) :max-tokens)))
    (is (eql 256000 (getf (last-header-config (agent-session agent)) :max-tokens)))
    (is (same (list (list :max-tokens t)) (header-defaults (agent-session agent))))))

(test rematerializes-the-selected-adapter-max-tokens-default-after-a-provider-switch
  (let* ((deepseek (route-adapter (list (text-response "deepseek"))
                                  :default-max-tokens 256000))
         (other (route-adapter (list (text-response "other")) :default-max-tokens 8192))
         (ctx (harness.routes (list "deepseek" deepseek) (list "other" other)))
         (agent (create-agent ctx "adapter-max-tokens-switch"
                              (list :provider "deepseek" :model "deepseek-model"))))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (let ((config (funcall next)))
                    (if (eql 2 (getf payload :turn))
                        (plist-merge config :provider "other" :model "other-model")
                        config))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (eql 256000 (getf (nth-request deepseek 0) :max-tokens)))
    (is (eql 8192 (getf (nth-request other 0) :max-tokens)))
    (is (same (list 256000 8192) (header-config-field (agent-session agent) :max-tokens)))
    (is (same (list (list :max-tokens t) (list :max-tokens t))
              (header-defaults (agent-session agent))))))

(test preserves-an-explicit-agent-max-tokens-cap-across-a-provider-switch
  (let* ((deepseek (route-adapter (list (text-response "deepseek"))
                                  :default-max-tokens 256000))
         (other (route-adapter (list (text-response "other")) :default-max-tokens 8192))
         (ctx (harness.routes (list "deepseek" deepseek) (list "other" other)))
         (agent (create-agent ctx "explicit-max-tokens-switch"
                              (list :provider "deepseek" :model "deepseek-model"
                                    :max-tokens 4096))))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (let ((config (funcall next)))
                    (if (eql 2 (getf payload :turn))
                        (plist-merge config :provider "other" :model "other-model")
                        config))))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (eql 4096 (getf (nth-request deepseek 0) :max-tokens)))
    (is (eql 4096 (getf (nth-request other 0) :max-tokens)))
    (is (same (list 4096 4096) (header-config-field (agent-session agent) :max-tokens)))
    ;; Nothing here was the adapter's to choose, so no default is ever recorded.
    (is (same (list nil nil) (header-defaults (agent-session agent))))))

(test keeps-exact-model-resolution-request-logging-and-dispatch-on-one-registration
  ;; Resolution, the logged header, and dispatch must all belong to the adapter
  ;; registration taken when the request was prepared: a registration replaced
  ;; while resolution was in flight cannot contribute to either the header or the
  ;; call.
  (let* ((ctx (harness.routes))
         (second (route-adapter (list (text-response "second"))
                                :reasoning (efforts "max" '("max" "Max"))))
         (dispose nil)
         (first nil)
         (agent nil))
    (setf first (rotating-adapter
                 (list (text-response "first"))
                 (efforts "high" '("high" "High"))
                 (lambda ()
                   (funcall dispose)
                   (llm-register-adapter ctx (list "mock") second))))
    (setf dispose (llm-register-adapter ctx (list "mock") first))
    (setf agent (create-agent ctx "effort-hmr"))
    (agent-followup agent (user-text "go"))
    (is (same '("high") (request-field first :reasoning-effort)))
    (is (zerop (length (mock-adapter-requests second))))
    (is (equal "high" (getf (last-header-config (agent-session agent))
                            :reasoning-effort)))))

(test does-not-swallow-a-failure-from-exact-model-resolution
  ;; The original iterates `['plain error', 'LLM error']' through one `it.each'.
  (dolist (kind '(("plain error" . t) ("LLM error" . nil)))
    (let* ((plain (cdr kind))
           (failure (if plain
                        (make-condition 'simple-error
                                        :format-control "reasoning metadata failed")
                        (make-llm-error "unsupported effort" "UNSUPPORTED_REASONING_EFFORT")))
           (adapter (refusing-adapter failure))
           (ctx (reconstruction-harness adapter))
           (agent (create-agent ctx (format nil "reasoning-~a" (car kind)))))
      (agent-followup agent (user-text "go"))
      (let ((reason (getf (car (last (turn-end-reasons (agent-session agent)))) :error)))
        (if plain
            (is (same (list :message (error-chain failure) :code "UNKNOWN") reason))
            (is (same (llm-error-failure failure) reason))))
      (is (zerop (length (mock-adapter-requests adapter)))))))

(test lets-a-short-circuiting-llm-stream-listener-own-an-unregistered-route
  (let* ((ctx (harness.routes))
         (observed nil))
    (context-on ctx 'llm/stream
                (lambda (options next)
                  (declare (ignore next))
                  (setf observed options)
                  (text-response "owned")))
    (let ((agent (create-agent ctx "listener-owned"
                               (list :provider "listener" :model "virtual"))))
      (agent-followup agent (user-text "go"))
      (is (equal "listener" (getf observed :provider)))
      (is (equal "virtual" (getf observed :model)))
      (is (same (list :provider "listener" :model "virtual")
                (getf (session-request-header (agent-session agent)) :config)))
      ;; The listener's own reply is the turn's assistant message, so it is in the
      ;; derived history exactly where a served request would have put it.
      (let ((messages (session-derive-messages (agent-session agent))))
        (is (carries-text-p (aref messages (1- (length messages))) "owned"))))))

(test a-compaction-replace-rewrites-the-resend-and-the-log-explains-it
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (let ((config (funcall next)))
                    (if (eql 2 (getf payload :turn))
                        (plist-merge config :max-tokens 1024)
                        config))))
    (agent-followup agent (user-text "first"))
    ;; Node 0 is the system prompt; the compaction range starts after it.
    (let ((nodes (surface-seqs (agent-session agent))))
      (session-append (agent-session agent) :user/message
                      (user-text "[summary of turn 1]" :plugin "test-compact")
                      :surface-op (make-replace-surface-op (second nodes) (third nodes))
                      :source-event-seqs (vector (second nodes) (third nodes))))
    (agent-followup agent (user-text "second"))
    (let ((second (nth-request adapter 1)))
      ;; The rewritten history: the summary replaces turn 1's user and assistant
      ;; pair behind the system prompt.
      (is (eq :system (message-role (first (request-messages second)))))
      (is (carries-text-p (second (request-messages second)) "[summary of turn 1]"))
      (is (same '((:initial nil) (:change t))
                (header-snapshots (agent-session agent)))))))

(test starts-a-new-request-series-when-compaction-rewrites-a-retry-in-the-same-step
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "request is too large"
                                                                "CONTEXT_LENGTH")
                                               (text-response "recovered"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "same-step-compaction")))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore next))
                  (let* ((session (agent-session (getf payload :agent)))
                         (first-node (second (surface-seqs session))))
                    (unless first-node
                      (error "request has no surface message to compact"))
                    (session-append session :user/message
                                    (user-text "[summary for retry]" :plugin "test-compact")
                                    :surface-op (make-replace-surface-op first-node first-node)
                                    :source-event-seqs (vector first-node))
                    (list :kind :retry))))
    (agent-followup agent (user-text "first series"))
    (is (= 2 (length (served-requests adapter))))
    (is (carries-text-p (second (request-messages (nth-request adapter 1)))
                        "[summary for retry]"))
    ;; The rewrite happens behind the step's own boundary, so the retry is a new
    ;; series even though the header never changed.
    (is (same '(:initial :series) (header-reasons (agent-session agent))))))

(test a-system-prompt-change-replaces-node-0-and-starts-a-new-series
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two")
                                               (text-response "three"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (same '(:initial) (header-reasons (agent-session agent))))
    (add-prompt-section ctx "extra" "new guidance")
    (agent-followup agent (user-text "third"))
    (let* ((system-nodes (system-events (agent-session agent)))
           (head-event (first system-nodes))
           (changed (second system-nodes))
           (third (nth-request adapter 2)))
      (is (same '(:initial :series) (header-reasons (agent-session agent))))
      (is (= 2 (length system-nodes)))
      (is (same (list :op :replace :start-seq (event-seq head-event)
                      :end-seq (event-seq head-event))
                (event-surface-op changed)))
      (is (same (vector (event-seq head-event)) (event-source-event-seqs changed)))
      (is (eq :system (message-role (first (request-messages third)))))
      (is (carries-text-p (first (request-messages third)) "new guidance"))
      (is (eql (event-seq changed) (first (surface-seqs (agent-session agent)))))
      ;; History is preserved across the change — only node 0 moved.
      (is (> (length (request-messages third))
             (length (request-messages (nth-request adapter 1))))))))

(test on-an-in-history-route-a-prompt-change-appends-after-the-cached-history
  (let* ((adapter (route-adapter (list (text-response "one") (text-response "two")
                                       (text-response "three") (text-response "four"))
                                 :system-prompt-update :in-history))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (agent-followup agent (user-text "first"))
    (is (same (list :provider "mock" :model "mock" :system-prompt-update :in-history)
              (session-request-context (agent-session agent))))
    (agent-followup agent (user-text "second"))
    (add-prompt-section ctx "extra" "new guidance")
    (agent-followup agent (user-text "third"))
    ;; No new series: the header stays, node 0 stays, and the prompt update
    ;; follows the cached prefix.
    (is (same '(:initial) (header-reasons (agent-session agent))))
    (let ((system-nodes (system-events (agent-session agent))))
      (is (= 2 (length system-nodes)))
      (is (eq :append (event-surface-op (second system-nodes))))
      (is (eql (event-seq (first system-nodes)) (first (surface-seqs (agent-session agent))))))
    (is (prefix-extension-p (nth-request adapter 1) (nth-request adapter 2)))
    (let* ((previous (request-messages (nth-request adapter 1)))
           (third (request-messages (nth-request adapter 2)))
           (appended (nthcdr (length previous) third)))
      (is (same '(:assistant :system :user) (mapcar #'message-role appended)))
      (is (carries-text-p (second appended) "new guidance"))
      (is (not (carries-text-p (first third) "new guidance"))))
    ;; An unchanged prompt adds nothing on the next step.
    (agent-followup agent (user-text "fourth"))
    (is (= 2 (length (system-events (agent-session agent)))))
    (is (prefix-extension-p (nth-request adapter 2) (nth-request adapter 3)))))

(test on-an-in-history-route-a-series-start-folds-a-change-into-node-0
  (let* ((adapter (route-adapter (list (text-response "one") (text-response "two")
                                       (text-response "three") (text-response "four"))
                                 :system-prompt-update :in-history))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1"))
         (start-series nil))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (declare (ignore payload))
                  (let ((decision (funcall next)))
                    (if (and (eq (getf decision :kind) :enter) start-series)
                        (plist-merge decision :starts-request-series t)
                        decision))))
    (agent-followup agent (user-text "first"))
    ;; A series start with only node 0: the change rewrites node 0, because the
    ;; cache is lost anyway.
    (let ((dispose-section (add-prompt-section ctx "extra" "new guidance")))
      (setf start-series t)
      (agent-followup agent (user-text "second"))
      (let ((system-nodes (system-events (agent-session agent))))
        (is (= 2 (length system-nodes)))
        (is (same (list :op :replace :start-seq (event-seq (first system-nodes))
                        :end-seq (event-seq (first system-nodes)))
                  (event-surface-op (second system-nodes)))))
      (is (same '(:initial :series) (header-reasons (agent-session agent))))
      ;; A continuing series appends a mid-history node…
      (setf start-series nil)
      (funcall dispose-section)
      (setf dispose-section (add-prompt-section ctx "extra" "newer guidance"))
      (agent-followup agent (user-text "third"))
      (let ((system-nodes (system-events (agent-session agent))))
        (is (= 3 (length system-nodes)))
        (is (eq :append (event-surface-op (third system-nodes)))))
      ;; A broken series normalizes every active prompt version, preserving the
      ;; messages in between.
      (setf start-series t)
      (funcall dispose-section)
      (add-prompt-section ctx "extra" "newest guidance")
      (agent-followup agent (user-text "fourth"))
      (let* ((system-nodes (system-events (agent-session agent)))
             (emptied (fourth system-nodes))
             (head (fifth system-nodes))
             (blocks (loop for message in (request-messages (nth-request adapter 3))
                           when (eq (message-role message) :system)
                             collect (aref (message-content message) 0))))
        (is (= 5 (length system-nodes)))
        (is (zerop (length (message-content (getf (event-data emptied) :message)))))
        (is (same (list :op :replace :start-seq (event-seq (third system-nodes))
                        :end-seq (event-seq (third system-nodes)))
                  (event-surface-op emptied)))
        (is (eql (event-seq head) (first (surface-seqs (agent-session agent)))))
        (is (= 1 (length blocks)))
        (is (contains "newest guidance" (getf (first blocks) :text)))))))

(test on-an-in-history-route-a-compaction-replace-re-baselines-node-0
  (let* ((adapter (route-adapter (list (text-response "one") (text-response "two"))
                                 :system-prompt-update :in-history))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (agent-followup agent (user-text "first"))
    ;; Node 0 is the system prompt; the compaction range starts after it.
    (let ((nodes (surface-seqs (agent-session agent))))
      (session-append (agent-session agent) :user/message
                      (user-text "[summary of turn 1]" :plugin "test-compact")
                      :surface-op (make-replace-surface-op (second nodes) (third nodes))
                      :source-event-seqs (vector (second nodes) (third nodes))))
    (add-prompt-section ctx "extra" "new guidance")
    (agent-followup agent (user-text "second"))
    (let ((system-nodes (system-events (agent-session agent))))
      (is (= 2 (length system-nodes)))
      (is (same (list :op :replace :start-seq (event-seq (first system-nodes))
                      :end-seq (event-seq (first system-nodes)))
                (event-surface-op (second system-nodes)))))
    (is (same '(:system :user :user)
              (mapcar #'message-role (request-messages (nth-request adapter 1)))))
    (is (same '(:initial :series) (header-reasons (agent-session agent))))))

(test on-an-in-history-route-a-tool-schema-change-re-baselines-node-0
  (let* ((adapter (route-adapter (list (text-response "one") (text-response "two"))
                                 :system-prompt-update :in-history))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1")))
    (agent-followup agent (user-text "first"))
    (register-echo ctx)
    (add-prompt-section ctx "extra" "new guidance")
    (agent-followup agent (user-text "second"))
    (is (same '((:initial nil) (:change t))
              (header-snapshots (agent-session agent))))
    (let ((system-nodes (system-events (agent-session agent))))
      (is (= 2 (length system-nodes)))
      (is (same (list :op :replace :start-seq (event-seq (first system-nodes))
                      :end-seq (event-seq (first system-nodes)))
                (event-surface-op (second system-nodes)))))
    (is (= 1 (count :system (mapcar #'message-role
                                    (request-messages (nth-request adapter 1))))))))

(test an-inject-during-the-agent-request-waterfall-joins-the-next-request
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two")
                                               (text-response "three"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "a1"))
         (injected nil))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (declare (ignore payload))
                  (unless injected
                    (setf injected t)
                    (agent-inject agent (user-text "[late context]" :plugin "test")))
                  (funcall next)))
    (agent-followup agent (user-text "first"))
    ;; The inject landed in the log after the boundary: not in THIS request…
    (is (not (request-carries-text-p (nth-request adapter 0) "[late context]")))
    (is (some (lambda (event)
                (and (eq (event-type event) :user/message)
                     (eq (getf (getf (event-data event) :source) :kind) :plugin)))
              (coerce (session-events (agent-session agent) 0 nil :decode nil) 'list)))
    (agent-followup agent (user-text "second"))
    ;; …but in the next one, at its logged position.
    (is (request-carries-text-p (nth-request adapter 1) "[late context]"))))

(test a-fresh-loop-instance-over-a-seeded-log-anchors-with-a-resume-snapshot
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "one"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "gen1")))
    (agent-followup agent (user-text "first"))
    ;; Second generation: a new agent whose session is seeded with the first one's
    ;; full log, which is the resume and fork path.
    (let* ((adapter2 (make-instance 'mock-adapter :script (list (text-response "two"))))
           (ctx2 (reconstruction-harness adapter2))
           (agent2 (seeded-agent ctx2 "gen2-session"
                                 (session-events (agent-session agent) 0 nil :decode nil) "mock")))
      (agent-followup agent2 (user-text "second"))
      (is (= 2 (length (header-events (agent-session agent2)))))
      (is (same '(:resume) (last (header-reasons (agent-session agent2)))))
      ;; An identical head and an unchanged system node across the restart: a
      ;; byte-identical continuation.
      (is (same (first (request-messages (nth-request adapter2 0)))
                (first (request-messages (nth-request adapter 0)))))
      (is (= 1 (length (system-events (agent-session agent2)))))
      (is (prefix-extension-p (nth-request adapter 0) (nth-request adapter2 0))))))

(test theorem-every-request-rebuilds-from-the-session-log-alone
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "echo" '(:text "one")
                                                                   "calling")
                                               (text-response "done")
                                               (text-response "after change"))))
         (ctx (reconstruction-harness adapter)))
    (register-echo ctx)
    (let ((agent (create-agent ctx "a1")))
      (agent-followup agent (user-text "go"))
      (add-prompt-section ctx "extra" "now with guidance")
      (context-on ctx :agent/request
                  (lambda (payload next)
                    (declare (ignore payload))
                    (plist-merge (funcall next)
                                 :temperature 0.5 :max-tokens 99 :stop (vector "<END>"))))
      (agent-followup agent (user-text "again"))
      (let* ((requests (served-requests adapter))
             (events (session-events (agent-session agent) 0 nil :decode nil))
             (step-starts (loop for event across events
                                when (eq (event-type event) :step/start) collect event)))
        (is (= 3 (length requests)))
        (is (= 3 (length step-starts)))
        (loop for request in requests
              for index from 0
              for step-start = (nth index step-starts)
              for turn = (getf (event-data step-start) :turn)
              for step = (getf (event-data step-start) :step)
              do (let* ((settlement
                          (loop for event across events
                                when (and (member (event-type event)
                                                  '(:assistant/message :assistant/attempt))
                                          (eql turn (getf (event-data event) :turn))
                                          (eql step (getf (event-data event) :step)))
                                  return event))
                        (prefix (subseq events 0 (event-seq settlement)))
                        ;; The entered batch is logged after step/start, so the
                        ;; complete dispatch prefix rebuilds from a fresh session.
                        (rebuilt (session-create (format nil "rebuild-~d" index)
                                                 :seed prefix))
                        (header (fold-request-header
                                 (map 'vector #'decode-event prefix)))
                        (config (getf header :config)))
                   ;; Messages…
                   (is (same (getf request :messages)
                             (session-derive-messages rebuilt)))
                   ;; …and the header, which is the latest snapshot up to this
                   ;; step's dispatch.
                   (is (equal (getf request :model) (getf config :model)))
                   (is (equal (getf request :reasoning-effort)
                              (getf config :reasoning-effort)))
                   (is (null (getf request :system)))
                   (is (same (getf request :tools) (getf header :tools)))
                   (is (equal (getf request :temperature) (getf config :temperature)))
                   (is (equal (getf request :max-tokens) (getf config :max-tokens)))
                   (is (same (getf request :stop) (getf config :stop)))))))))

;;; ---------------------------------------------------------------------------
;;; Request/context capacity records
;;; ---------------------------------------------------------------------------

(test records-capacity-once-and-skips-it-while-the-route-is-unchanged
  (let* ((adapter (capacity-adapter '(("mock" . 128000))
                                    (list (text-response "a") (text-response "b"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "capacity-dedup")))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (let ((records (context-records (agent-session agent))))
      (is (= 1 (length records)))
      (is (same (list :provider "mock" :model "mock" :context-window 128000)
                (event-data (first records))))
      ;; Log-only: not a surface event, so it can never reach a model request.
      (is (not (find (event-seq (first records))
                     (surface-seqs (agent-session agent))))))))

(test records-a-second-capacity-when-the-route-changes-mid-session
  (let* ((adapter (capacity-adapter '(("small" . 64000) ("large" . 256000))
                                    (list (text-response "a") (text-response "b"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "capacity-switch" (list :model "small"))))
    (agent-followup agent (user-text "first"))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (if (eq agent (getf payload :agent))
                      (list :provider "mock" :model "large")
                      (funcall next))))
    (agent-followup agent (user-text "second"))
    (is (same '(64000 256000)
              (mapcar (lambda (event) (getf (event-data event) :context-window))
                      (context-records (agent-session agent)))))))

(test records-and-deduplicates-a-route-whose-adapter-advertises-no-capacity
  (let* ((ctx (reconstruction-harness (make-instance 'mock-adapter
                                      :script (list (text-response "a")
                                                    (text-response "b")))))
         (agent (create-agent ctx "capacity-absent")))
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (same (list (list :provider "mock" :model "mock"))
              (mapcar #'event-data (context-records (agent-session agent)))))))

(test clears-a-previous-capacity-when-the-next-route-advertises-none
  (let* ((adapter (capacity-adapter '(("known" . 64000))
                                    (list (text-response "a") (text-response "b"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "capacity-clear" (list :model "known")))
         (model "known"))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (if (eq agent (getf payload :agent))
                      (list :provider "mock" :model model)
                      (funcall next))))
    (agent-followup agent (user-text "first"))
    (setf model "unknown")
    (agent-followup agent (user-text "second"))
    (is (same (list (list :provider "mock" :model "known" :context-window 64000)
                    (list :provider "mock" :model "unknown"))
              (mapcar #'event-data (context-records (agent-session agent)))))))

;;; ---------------------------------------------------------------------------
;;; Request version labels
;;; ---------------------------------------------------------------------------

(defun version-records (session)
  "SESSION's request/versions events, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :request/versions) collect event))

(test records-prompt-tool-and-model-versions-and-dedups-unchanged-requests
  (let* ((adapter (route-adapter (list (text-response "one")
                                       (text-response "two")
                                       (text-response "three"))))
         (ctx (reconstruction-harness adapter))
         (agent (create-agent ctx "request-versions")))
    (agent-followup agent (user-text "first"))
    (let* ((records (version-records (agent-session agent)))
           (labels (event-data (first records))))
      (is (= 1 (length records)))
      (is (= 16 (length (getf labels :prompt-version))))
      (is (= 16 (length (getf labels :tools-version))))
      (is (string= "mock/mock" (getf labels :model-version))))
    ;; An unchanged prompt, tool set, and model logs no second version event.
    (agent-followup agent (user-text "second"))
    (is (= 1 (length (version-records (agent-session agent)))))
    ;; A changed prompt section is a new prompt version.
    (add-prompt-section ctx "extra" "new guidance")
    (agent-followup agent (user-text "third"))
    (let* ((records (version-records (agent-session agent)))
           (before (event-data (first records)))
           (after (event-data (second records))))
      (is (= 2 (length records)))
      (is (not (string= (getf before :prompt-version)
                        (getf after :prompt-version))))
      (is (string= (getf before :tools-version)
                   (getf after :tools-version))))))
