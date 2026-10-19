;;;; deployment.lisp --- the deployment a transport drives, and one turn on it
;;;;
;;;; A driver owns a deployment; a transport only drives it.  That is why the
;;;; mount lives here rather than in the socket: SERVER.LISP and TERMINAL.LISP
;;;; both boot through BOOT-TREE, and only the first of them opens a port.
;;;;
;;;; RUN-TURN drives one turn on one agent, and TURN-TRANSCRIPT reads back what
;;;; that turn appended.  The transcript comes from the session's derived history
;;;; once the turn settles rather than from a listener on the provider's stream:
;;;; this port has no event loop to deliver a listener on, and the price is that
;;;; a surface shows a turn whole instead of token by token.
;;;;
;;;; Differently from the original:
;;;;
;;;;   The configuration is one plist, and its defaults are stated here
;;;;     Upstream applies user patches over a bundle and lets expressions read the
;;;;     environment.  `%RESOLVE-CONFIG' is the one place this port turns START
;;;;     options and the environment into the values the rows and the agent need,
;;;;     so the socket and the terminal cannot disagree about them.
;;;;
;;;;   The transcript is read from the session, not from the run's stream
;;;;     `packages/bundle/headless' subscribes to the provider's live stream and
;;;;     writes reasoning deltas as they arrive.  The readers here take the
;;;;     settled history instead, which is the same history the JSON-RPC answer is
;;;;     derived from, so a surface has one source of truth rather than two.

(in-package #:eikonal.harness.boot.minimal-driver)

(defparameter +bin-name+ "eikonal.harness.boot.minimal-driver"
  "The diagnostic prefix every boot failure from this driver carries.")

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(defun %cwd-string ()
  "The working directory as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %config-merge (base overrides)
  "BASE with each key of OVERRIDES replaced in place.

GETF reads a key's first occurrence, so a key stated twice would keep the base
value; replacing in place is what makes an override visible."
  (let ((result (copy-list base)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun %parse-context-window (text)
  "TEXT as a positive integer, or NIL when it states nothing.

The original reads `Number(process.env.DSH_CONTEXT_WINDOW ?? 1000000)', so a value
that is not a number is a misconfiguration rather than a variable to ignore; the
whole string has to be the number, which is what makes `1000000x' a refusal."
  (when (and text (plusp (length text)))
    (multiple-value-bind (value end) (parse-integer text :junk-allowed t)
      (unless (and value (= end (length text)) (plusp value))
        (error 'driver-config-error :name :context-window))
      value)))

(defun resolve-config (options)
  "The resolved driver configuration for the START options plist OPTIONS.

The workspace defaults to the working directory, the port to 0 (an ephemeral
port), the provider and model to this port's llm-deepseek defaults, the
credential reference to `DEEPSEEK_API_KEY', and the endpoint to whatever
`DEEPSEEK_BASE_URL' states (omitted when it states nothing, so llm-deepseek's own
default applies).  `:CONFIG-OVERRIDES' is merged over all of it, then validated.
An override may also state `:PROTOCOL' (`:messages' or `:chat-completions') and,
to point llm-deepseek at a local endpoint, a `:BASE-URL'."
  (let* ((config (list :workspace (or (getf options :workspace) (%cwd-string))
                       :port (or (getf options :port) 0)
                       :provider +default-provider+
                       :model +default-model+
                       :api-key-env +default-api-key-env+
                       :base-url (uiop:getenv +base-url-env+)
                       :system-prompt (uiop:getenv +system-prompt-env+)
                       :context-window (%parse-context-window
                                        (uiop:getenv +context-window-env+))))
         (config (%config-merge config (getf options :config-overrides))))
    (unless (and (stringp (getf config :workspace))
                 (plusp (length (getf config :workspace))))
      (error 'driver-config-error :name :workspace))
    (unless (and (integerp (getf config :port)) (<= 0 (getf config :port) 65535))
      (error 'driver-config-error :name :port))
    (dolist (name '(:provider :model :api-key-env))
      (unless (and (stringp (getf config name)) (plusp (length (getf config name))))
        (error 'driver-config-error :name name)))
    (when (getf config :base-url)
      (unless (stringp (getf config :base-url))
        (error 'driver-config-error :name :base-url)))
    ;; The persona may be absent (the row supplies the original's sentence), but a
    ;; stated one must be text: an empty string is a stated, empty persona.
    (when (getf config :system-prompt)
      (unless (stringp (getf config :system-prompt))
        (error 'driver-config-error :name :system-prompt)))
    (when (getf config :context-window)
      (unless (and (integerp (getf config :context-window))
                   (plusp (getf config :context-window)))
        (error 'driver-config-error :name :context-window)))
    (when (getf config :protocol)
      (unless (member (getf config :protocol) '(:messages :chat-completions))
        (error 'driver-config-error :name :protocol)))
    config))

;;; ---------------------------------------------------------------------------
;;; Booting and disposing the tree
;;; ---------------------------------------------------------------------------

(defun boot-tree (config)
  "Mount the minimal tree for CONFIG and answer (VALUES CTX TREE-PATH).

A tree that fails to mount removes the file it was written to before signalling,
so a failed boot leaves no generated file behind."
  (let ((path (write-tree-file config)))
    (values (handler-case (eikonal.harness.boot.app-boot:boot +bin-name+ path)
              (error (condition)
                (ignore-errors (delete-file path))
                (error condition)))
            path)))

(defun dispose-tree (ctx path)
  "Dispose CTX, remove the tree file PATH, and answer T.

Disposal is idempotent and a failure in either step cannot strand the other, so a
teardown that is called twice, or on a half-built deployment, still answers T."
  (when ctx
    (handler-case (cordis:fiber-dispose (cordis:context-fiber ctx))
      (error () nil)))
  (when (and path (uiop:file-exists-p path))
    (ignore-errors (delete-file path)))
  t)

;;; ---------------------------------------------------------------------------
;;; One turn
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.closed-set:define-closed-set +agent-preset-keys+ agent-preset-key-p
  (:id :provider :model :reasoning-effort :max-tokens))

(defun normalize-agent-preset (preset config)
  "PRESET validated and merged over CONFIG, answering `(:options … :meta … :id …)'.

A preset is a keyword plist — the same shape the rest of this port uses for structured values —
and every key it may state is closed: `:id` names the preset (recorded on the session as
`:agent-preset', which is what a reader asks to learn how an agent was created), `:provider' and
`:model' override the deployment's route, and `:reasoning-effort' / `:max-tokens' travel to the
agent loop, which already validates the token cap.

An unknown key is refused rather than ignored: a caller that writes `:temprature' must find out
here, not by observing that the model ignored its choice.  A NIL preset answers exactly what the
driver passed before presets existed, so an unpresetted caller is unchanged."
  (let ((id (getf preset :id)))
    (dolist (key (loop for (key nil) on preset by #'cddr collect key))
      (unless (agent-preset-key-p key)
        (error "agent preset key ~s is not one of ~s" key +agent-preset-keys+)))
    (when preset
      (unless (and (stringp id) (plusp (length id)))
        (error "an agent preset must state a non-empty :id string")))
    (append
     (list :id id
           :meta (when preset (list :agent-preset id))
           :options (append (list :provider (if (member :provider preset)
                                               (getf preset :provider)
                                               (getf config :provider))
                                  :model (if (member :model preset)
                                             (getf preset :model)
                                             (getf config :model)))
                            (loop for key in '(:reasoning-effort :max-tokens)
                                  when (member key preset)
                                    append (list key (getf preset key))))))))

(defun create-agent (ctx config cwd &optional id &key preset)
  "Create one agent under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE).

CONFIG supplies the deployment's provider route and model; CWD, when stated, becomes the
session's working directory.  ID defaults to a fresh `session-<uuid>', and it is answered because
it is the name a caller resumes the session by.  DISPOSE tears the agent down — cancels it,
closes its durable session handle, and unregisters it — so a host that keeps the agent's
identity for later resume (an editor's chat record) can release it without disposing the tree.

PRESET, when stated, is the main agent's preset plist (see NORMALIZE-AGENT-PRESET): its route
overrides CONFIG and its `:id' is recorded on the session, so a caller can ask which preset an
agent was created with instead of inferring it from the model that answered.

When the deployment mounts the `agentPresets' registry, the new Agent joins the preset's live
composition before publication — the row set is what provides its tools and persona, so joining
after the first turn began would hand that turn the host tree's base tools instead.  A deployment
without the registry (the minimal tree) keeps the preset's route-and-identity meaning."
  (let* ((service (cordis:context-get ctx +agent-loop-service-name+))
         (id (or id (format nil "session-~a" (eikonal.harness.util.crypto:random-uuid))))
         (normalized (normalize-agent-preset preset config))
         (meta (append (getf normalized :meta)
                       (when cwd (list :cwd cwd))))
         (presets (cordis:context-get
                   ctx eikonal.harness.preset.agent-preset-registry:+agent-presets-service-name+
                   :strict nil))
         (handle
           (eikonal.harness.core.agent:agent-factory-create-agent
            service ctx
            (list :session-id id
                  :agent-options (getf normalized :options)
                  :meta meta
                  :setup (when presets
                           (lambda (agent-ctx agent)
                             (declare (ignore agent))
                             (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-mount
                              presets agent-ctx (getf preset :id))
                             ;; The publish path calls a non-NIL setup return value as the
                             ;; commit thunk; MOUNT answers the preset id string.
                             nil))))))
    (values (getf handle :agent) id (getf handle :dispose))))

(defun resume-agent (ctx config id &key preset)
  "Resume one persisted agent under CTX for CONFIG and answer (VALUES AGENT ID).

ID names the session log to open for write; it is the identity CREATE-AGENT
answers.  The persisted log is the source of the conversation, so a host that
keeps the id (an editor's chat record, a notebook cell) can reopen the same
conversation after disposing the tree and rebooting the image.

Resuming takes write ownership of the session first, which excludes a concurrent
resume of the same id in this process.  A missing log, an incompatible format, or
a session already owned signals; the caller decides whether to start a new
conversation.  The minimal tree mounts no persistence backend, so resume there
signals `unconfigured-persistence-error' rather than inventing a history.

PRESET, when stated, rejoins the live preset composition exactly as CREATE-AGENT
does; the persisted session's own event history is restored independently."
  (let* ((service (cordis:context-get ctx +agent-loop-service-name+))
         (normalized (normalize-agent-preset preset config))
         (presets (cordis:context-get
                   ctx eikonal.harness.preset.agent-preset-registry:+agent-presets-service-name+
                   :strict nil))
         (handle
           (eikonal.harness.core.agent:agent-factory-resume
            service ctx
            (list :resume-session-id id
                  :agent-options (getf normalized :options)
                  :setup (when presets
                           (lambda (agent-ctx agent)
                             (declare (ignore agent))
                             (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-mount
                              presets agent-ctx (getf preset :id))
                             ;; %SETUP-AND-PUBLISH calls a non-NIL setup return value as the
                             ;; commit thunk; MOUNT answers the preset id string, so swallow it.
                             nil))))))
    (values (getf handle :agent) id (getf handle :dispose))))

(defun run-turn (agent prompt)
  "Send PROMPT to AGENT as one user message, drive the turn, and answer its session.

A driver's wake-up is synchronous in this port, so the turn has run to its end by
the time this returns."
  (agent-followup agent
                  (create-user-message (vector (list :type :text :text prompt))
                                       (list :kind :user)))
  (agent-session agent))

;;; ---------------------------------------------------------------------------
;;; Reading a turn back
;;; ---------------------------------------------------------------------------

(defun %message-text (message)
  "The concatenated text of MESSAGE's text content blocks."
  (with-output-to-string (out)
    (loop for block across (message-content message)
          when (eq (content-block-type block) :text)
            do (write-string (content-block-text block) out))))

(defun session-answer (session)
  "The final assistant message's text, read out of SESSION's derived history.

The last assistant message is the one the model finished on; an earlier one may
hold only a tool call, so its text is not the turn's answer."
  (let ((messages (session-derive-messages session))
        (found nil))
    (loop for index from (1- (length messages)) downto 0
          for message = (aref messages index)
          when (eq (message-role message) :assistant)
            do (setf found message)
               (return))
    (if found (%message-text found) "")))

(defun turn-transcript (session since)
  "The rows SESSION's history gained from message index SINCE, oldest first.

A row is a plist whose `:KIND' is `:reasoning', `:text', `:tool-call' (`:NAME' and
`:ARGUMENTS'), or `:tool-result' (`:TEXT' and `:IS-ERROR'), so a surface renders
one turn's work without knowing which tools the tree mounted.  A user message's
own text is left out: the caller typed it and already has it.

A tool result is a native V4 `:TOOL'-role message, so its row is made from the
message itself: `:TEXT' is the message's own text blocks (there is no wrapping
`tool-result' block to descend into) and `:IS-ERROR' is the message's failure
member.  The V3 shape — a user message holding a `tool-result' block — never
reaches this reader, because the derived history states the current format.

A `:text' row also carries `:FINAL': true when its assistant message has no
tool-call block, meaning it is the step's own answer rather than narration
between tool calls.  A surface that only blows up the final answers (eikonal's
chat panel) reads it to fold everything between them."
  (let ((messages (session-derive-messages session))
        (rows '()))
    (flet ((row (&rest fields) (push fields rows)))
      (loop for index from since below (length messages)
            for message = (aref messages index)
            for has-tool-calls = (loop for block across (message-content message)
                                       thereis (eq (content-block-type block) :tool-call))
            do (if (eq (message-role message) :tool)
                   (row :kind :tool-result
                        :text (%message-text message)
                        :is-error (not (null (getf message :is-error))))
                   (loop for block across (message-content message)
                         do (case (content-block-type block)
                              (:reasoning
                               (row :kind :reasoning
                                    :text (content-block-text block)))
                              (:text
                               (when (eq (message-role message) :assistant)
                                 (row :kind :text
                                      :final (not has-tool-calls)
                                      :text (content-block-text block))))
                              (:tool-call
                               (row :kind :tool-call
                                    :name (content-block-name block)
                                    :arguments (content-block-arguments block))))))))
    (nreverse rows)))
