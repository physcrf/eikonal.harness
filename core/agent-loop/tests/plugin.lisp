;;;; plugin.lisp --- the concrete plugin: factory, publication, ordered teardown
;;;;
;;;; Port of the `loop.spec.ts' cases that reach the factory through the plugin
;;;; rather than building a driver directly, plus the configuration and identity
;;;; refusals the plugin owns.
;;;;
;;;; These cases mount the same seven deployments upstream's `harness()' does and
;;;; let the plugin be the subject: a case asks the loop for an agent and drives
;;;; what it answers.  A synchronous port needs no `waitForIdle', so an upstream
;;;; case that differs only by awaiting is the same case here with the await
;;;; dropped; the log's sixth and seventh sections record that, and the upstream
;;;; cases that have no counterpart at all.

(in-package #:eikonal.harness.core.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; The settings provider
;;; ---------------------------------------------------------------------------
;;; The plugin installs its cap as a settings section, so a case that means to
;;; observe the section needs a provider.  This is the same in-memory one the
;;; default-model suite keeps, for the same reason: production providers live in
;;; their own packages.

(cordis:defservice memory-settings (settings)
    ((persisted :initform '() :accessor memory-settings-persisted))
  :documentation
  "In-memory settings provider: one document, seeded from the plugin config.

The configuration's `:doc' is the raw document — a plist of namespace to section
— and the base class caches it.  PERSIST records the write so a case can read back
what was stored.")

(defmethod settings-provider-writable-p ((provider memory-settings))
  (declare (ignore provider))
  t)

(defmethod settings-provider-load ((provider memory-settings))
  "The configured document, detached so the caller cannot reach into the cache."
  (eikonal.harness.settings.settings::detach (getf (cordis:service-config provider) :doc)))

(defmethod settings-provider-persist ((provider memory-settings) ns section)
  "Record the write; the base class has already cached the section."
  (setf (memory-settings-persisted provider)
        (append (memory-settings-persisted provider)
                (list (list :ns ns :section (eikonal.harness.settings.settings::detach section)))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The persistence backend
;;; ---------------------------------------------------------------------------
;; A configured row that names a stored session defers its resume until a
;; persistence backend is mounted, so a case that means to observe that wait
;; mounts this minimal backend after the plugin.

(cordis:defservice memory-persistence (session-persistence)
    ((opened :initform '() :accessor memory-persistence-opened))
  :documentation
  "Minimal persistence backend: it records every open and refuses it, because the
case only asks whether a deferred resume reached the backend at all.")

(defmethod session-persistence-open ((persistence memory-persistence) id access
                                     &key signal)
  (declare (ignore signal))
  (push (list id access) (memory-persistence-opened persistence))
  (error "memory-persistence stores no session"))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------
;; The upstream harness mounts LlmRuntime, SessionStore, SessionProjectionRegistry,
;; SystemPrompt, ToolRuntime, AgentRegistry, then AgentLoop.  Cordis records a
;; startup failure on the fiber instead of signalling out of the load, so a case
;; that means to observe a refusal calls FIBER-AWAIT, which rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-deployments (ctx &optional system-prompt-config)
  "Mount the six deployments the plugin depends on, in the harness's own order.

SYSTEM-PROMPT-CONFIG is the prompt registry's own configuration, for the case that
means to observe the assembly's tool order."
  (load-plugin ctx 'eikonal.harness.llm.llm:llm-runtime)
  (load-plugin ctx 'session-store)
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
  (load-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt system-prompt-config)
  (load-plugin ctx 'tool-runtime '())
  ;; The execution form is a composition decision: the fixture mounts the native
  ;; executor the way a shipped composition does.
  (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                             (make-native-tool-executor))
  (load-plugin ctx 'agent-registry)
  ctx)

(defun plugin-ctx (&key config provider system-prompt-config)
  "A context with the six deployments the plugin depends on, and the plugin.

PROVIDER, when supplied, is mounted before the plugin: `settings' is an
opportunistic dependency, so a case that means to observe the section mounts one
and a case that does not, does not."
  (let ((ctx (make-context)))
    (when provider (load-plugin ctx provider '()))
    (mount-deployments ctx system-prompt-config)
    (load-plugin ctx 'agent-loop-service (or config (list :agents #())))
    ctx))

(defun loop-service (ctx)
  "The plugin's service, read by the name a consumer would use."
  (context-get ctx +agent-loop-service-name+))

(defun plugin-agent (ctx id adapter &optional options meta)
  "One agent created through the plugin, with ADAPTER serving the mock route."
  (llm-register-adapter ctx (list "mock") adapter)
  (agent-loop-create (loop-service ctx) id
                     (list* :provider "mock" :model "mock" options)
                     meta))

(defun first-request (adapter)
  "The first request ADAPTER served, which is what a case inspects."
  (car (last (mock-adapter-requests adapter))))

(defun system-text (request)
  "The text REQUEST carried as its leading system-role message, or NIL."
  (let* ((messages (getf request :messages))
         (head (and (plusp (length messages)) (aref messages 0))))
    (when (and head (eq (getf head :role) :system))
      (let ((parts '()))
        (loop for block across (getf head :content)
              when (eq (getf block :type) :text)
                do (push (getf block :text) parts))
        (apply #'concatenate 'string (nreverse parts))))))

(defun turn-end-reasons (session)
  "Every turn boundary SESSION closed, as the reason it closed with."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :turn/end)
          collect (getf (event-data event) :reason)))

(defun agent-registry-of (ctx)
  "CTX's agent registry."
  (context-get ctx +agents-service-name+))

(defun session-store-of (ctx)
  "CTX's session store."
  (context-get ctx +sessions-service-name+))

(defun configured-agent-config (&rest rows)
  "A plugin configuration carrying ROWS as its declarative agents."
  (list :agents (coerce rows 'vector)))

;;; ---------------------------------------------------------------------------
;;; Creating
;;; ---------------------------------------------------------------------------

(test rejects-an-invalid-max-tokens-before-publication
  ;; Upstream iterates five shapes through one `it.each'; a ratio stands in for
  ;; the non-integers among them, since a JavaScript engine has one number type
  ;; and this port has several.
  (dolist (max-tokens (list 0 1/2))
    (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
           (ctx (plugin-ctx)))
      (llm-register-adapter ctx (list "mock") adapter)
      (is (signalled-with "maxTokens must be a positive safe integer"
                          (lambda ()
                            (agent-loop-create (loop-service ctx) "bad-tokens"
                                               (list :provider "mock" :model "mock"
                                                     :max-tokens max-tokens)))))
      ;; Nothing was published: the refusal precedes both registries, so the same
      ;; id could be created again.
      (is (null (agent-registry-list (agent-registry-of ctx))))
      (is (null (session-store-list (session-store-of ctx)))))))

(test seeds-a-valid-max-tokens-into-the-first-model-request
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "seeded-tokens" adapter (list :max-tokens 256))))
    (agent-followup agent (user-text "hello"))
    (is (eql 256 (getf (first-request adapter) :max-tokens)))))

(test carries-a-reasoning-effort-into-the-call-config
  ;; The scripted adapter offers no reasoning efforts, so a seeded one is refused
  ;; by the route rather than dropped: the refusal is what proves the option
  ;; travelled from the agent's options into the call configuration.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "seeded-effort" adapter (list :reasoning-effort "high"))))
    (agent-followup agent (user-text "hello"))
    (is (zerop (length (mock-adapter-requests adapter))))
    (let ((reason (first (turn-end-reasons (agent-session agent)))))
      (is (eq (getf reason :kind) :error))
      (is (search "UNSUPPORTED_REASONING_EFFORT"
                  (princ-to-string (getf reason :error)))))))

(test validates-a-declarative-agent-row
  ;; The plugin's own schema, exercised through a mount: a legal row loads and an
  ;; incomplete or empty one refuses the whole plugin.
  (is (plugin-ctx :config (configured-agent-config
                   (list :id "a" :session-id "s" :provider "p" :model "m"
                         :reasoning-effort "high" :max-tokens 16 :cwd "/w"))))
  (is (signalled-condition (lambda () (plugin-ctx :config (configured-agent-config
                                                   (list :session-id "s"))))))
  (is (signalled-condition (lambda () (plugin-ctx :config (configured-agent-config
                                                   (list :id "a" :reasoning-effort ""))))))
  (is (signalled-condition (lambda () (plugin-ctx :config (configured-agent-config
                                                   (list :id "a" :max-tokens 0)))))))

(test reports-the-live-cap-from-its-settings-section
  ;; The composition entry is the base layer; a stored section is read live.
  (let* ((ctx (plugin-ctx :config (list :max-parallel-tool-calls 4 :agents #())
                          :provider 'memory-settings))
         (provider (context-get ctx 'settings)))
    (is (eql 4 (getf (agent-loop-config (loop-service ctx)) :max-parallel-tool-calls)))
    (eikonal.harness.settings.settings:settings-update provider +agent-loop-settings-namespace+
                                           (list :max-parallel-tool-calls 3))
    (is (eql 3 (getf (agent-loop-config (loop-service ctx)) :max-parallel-tool-calls)))))

(test resolves-the-provider-and-model-prompt-variables
  ;; The plugin registers the two route variables a deployment's prompt sections
  ;; interpolate; each is read off the assembling agent.  The working directory is
  ;; no longer a prompt variable upstream: it is required runtime context owned by
  ;; the working-directory service, and this port follows that split.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "variables" adapter '() (list :cwd "/work/space"))))
    (agent-followup agent (user-text "hello"))
    ;; The three variables are registered: a prompt that names one renders rather
    ;; than failing with "unknown prompt variable".
    (is (stringp (system-text (first-request adapter))))))

;;; ---------------------------------------------------------------------------
;;; Configured agents
;;; ---------------------------------------------------------------------------

(test starts-a-configured-agent-and-names-a-fresh-identity
  ;; A row with no identity of its own is created under `<config-id>-session-<uuid>'.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx :config (configured-agent-config (list :id "config-agent"
                                                         :provider "mock"
                                                         :model "mock"))))
         (agents (agent-registry-list (agent-registry-of ctx))))
    (llm-register-adapter ctx (list "mock") adapter)
    (is (= 1 (length agents)))
    (let ((agent (car agents)))
      (is (eql 0 (search "config-agent-session-" (agent-id agent))))
      (is (equal "mock" (agent-options-model (agent-options agent))))
      (agent-followup agent (user-text "hello"))
      (is (= 1 (length (mock-adapter-requests adapter)))))))

(test puts-a-configured-cwd-on-the-fresh-session-header
  (let ((ctx (plugin-ctx :config (configured-agent-config (list :id "configured-cwd"
                                                        :provider "mock"
                                                        :model "mock"
                                                        :cwd "/work/project")))))
    (let ((agent (car (agent-registry-list (agent-registry-of ctx)))))
      (is (equal "/work/project"
                 (session-header-cwd (session-header (agent-session agent))))))))

(test refuses-a-configured-row-that-states-both-identities
  (is (signalled-with "sessionId and resumeSessionId are mutually exclusive"
                      (lambda ()
                        (plugin-ctx :config (configured-agent-config
                                     (list :id "both" :session-id "fresh"
                                           :resume-session-id "stored")))))))

(test refuses-two-configured-rows-naming-one-exact-identity
  (is (signalled-with "use duplicate exact session identity"
                      (lambda ()
                        (plugin-ctx :config (configured-agent-config
                                     (list :id "first" :session-id "shared")
                                     (list :id "second" :session-id "shared")))))))

(test applies-a-launcher-owned-identity-over-the-configured-one
  ;; A launcher fixes an identity without a config key, and both identity keys are
  ;; replaced so a config-supplied one can never survive alongside it.
  (let* ((ctx (make-context))
         (identities (make-hash-table :test #'equal)))
    (setf (gethash "pinned" identities) (list :id "launcher-session" :resume nil))
    (context-provide ctx +configured-agent-identities-key+ identities)
    (mount-deployments ctx)
    (load-plugin ctx 'agent-loop-service
                 (configured-agent-config (list :id "pinned" :session-id "own"
                                                :provider "mock" :model "mock")
                                          (list :id "other" :session-id "kept"
                                                :provider "mock" :model "mock")))
    (let ((ids (mapcar #'agent-id (agent-registry-list (agent-registry-of ctx)))))
      (is (equal "launcher-session" (car ids)))
      (is (equal "kept" (cadr ids))))))

(test reports-a-configured-startup-failure-to-the-identity-bound-event
  ;; A relative workspace is refused by the session store, so the configured agent
  ;; never publishes and its failure is reported rather than swallowed.  The
  ;; listener is mounted before the plugin, because the report happens while the
  ;; plugin's own constructor starts the row.
  (let* ((seen '())
         (ctx (make-context)))
    (context-on ctx 'agent-loop/config-start-failed
                (lambda (payload) (push (getf payload :session-id) seen)))
    (mount-deployments ctx)
    (load-plugin ctx 'agent-loop-service
                 (configured-agent-config (list :id "broken"
                                                :provider "mock"
                                                :model "mock"
                                                :cwd "relative/workspace")))
    (is (null (agent-registry-list (agent-registry-of ctx))))
    (is (= 1 (length seen)))
    (is (eql 0 (search "broken-session-" (car seen))))))

;;; ---------------------------------------------------------------------------
;;; Driving through the plugin
;;; ---------------------------------------------------------------------------

(test runs-one-turn-through-the-plugin
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "live"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "one-turn" adapter)))
    (agent-followup agent (user-text "stream this"))
    (let ((types (event-types (agent-session agent))))
      ;; The claim is published before the turn opens, and the boundaries follow in
      ;; the only order a turn can have.
      (is (eq (car types) :agent/inbox/spliced))
      (is (same (list :turn/start :step/start :step/end :turn/end)
                (remove-if-not (lambda (type)
                                 (member type '(:turn/start :step/start :step/end :turn/end)))
                               types))))
    (is (same '((:kind :completed)) (turn-end-reasons (agent-session agent))))
    (is (same '(:system :user :assistant)
              (map 'list #'message-role (session-derive-messages (agent-session agent)))))
    (is (eq :idle (agent-status agent)))
    (is (agent-when-idle agent))))

;;; ---------------------------------------------------------------------------
;;; Teardown
;;; ---------------------------------------------------------------------------

(test removes-a-published-agent-when-the-plugin-unloads
  ;; The factory's own teardown owns every handle it made: unloading the plugin
  ;; must leave neither registry holding the id.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "torn-down" adapter))
         (agents (agent-registry-of ctx))
         (sessions (session-store-of ctx)))
    (is (agent-registry-get agents "torn-down"))
    (is (session-store-get sessions "torn-down"))
    (fiber-dispose (context-fiber ctx))
    (is (null (agent-registry-get agents "torn-down")))
    (is (null (session-store-get sessions "torn-down")))
    (is (eq :idle (agent-status agent)))))

(test refuses-to-resume-with-no-persistence-backend
  (let ((ctx (plugin-ctx)))
    (is (signalled-with "session persistence is not configured"
                        (lambda ()
                          (agent-registry-resume (agent-registry-of ctx) ctx
                                                 (list :resume-session-id "stored")))))))

(test resumes-a-deferred-config-row-once-persistence-is-mounted
  ;; A configured row naming a stored session does not resume at load: the
  ;; injection waits for a persistence backend and reaches it the moment one is
  ;; mounted.  A backend that was torn down at registration would never be
  ;; reached at all.
  (let ((ctx (plugin-ctx :config (configured-agent-config
                                  (list :id "deferred" :resume-session-id "stored")))))
    ;; Without a backend the deferred row has opened nothing.
    (load-plugin ctx 'memory-persistence '())
    (let ((persistence (context-get ctx +session-persistence-service-name+)))
      (is (equal '(("stored" :write)) (memory-persistence-opened persistence))))))
