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

(in-package #:dsh.boot.minimal-driver)

(defparameter +bin-name+ "dsh.boot.minimal-driver"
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

(defun %resolve-config (options)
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
    (values (handler-case (dsh.boot.app-boot:boot +bin-name+ path)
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

(defun create-agent (ctx config cwd &optional id)
  "Create one agent under CTX for CONFIG and answer (VALUES AGENT ID).

CONFIG supplies the provider route and the model; CWD, when stated, becomes the
session's working directory.  ID defaults to a fresh `session-<uuid>', and it is
answered because it is the name a caller resumes the session by."
  (let* ((service (cordis:context-get ctx +agent-loop-service-name+))
         (id (or id (format nil "session-~a" (dsh.util.crypto:random-uuid))))
         (meta (when cwd (list :cwd cwd))))
    (values (agent-loop-create service id
                               (list :provider (getf config :provider)
                                     :model (getf config :model))
                               meta)
            id)))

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

(defun %tool-result-text (block)
  "The concatenated text of the blocks nested in the tool-result BLOCK.

A result travels as a `:tool-result' block whose `:CONTENT' holds the tool's own
blocks, so the text a surface renders is one level down."
  (with-output-to-string (out)
    (loop for inner across (coerce (content-block-content block) 'vector)
          when (eq (content-block-type inner) :text)
            do (write-string (content-block-text inner) out))))

(defun turn-transcript (session since)
  "The rows SESSION's history gained from message index SINCE, oldest first.

A row is a plist whose `:KIND' is `:reasoning', `:text', `:tool-call' (`:NAME' and
`:ARGUMENTS'), or `:tool-result' (`:TEXT' and `:IS-ERROR'), so a surface renders
one turn's work without knowing which tools the tree mounted.  A user message's
own text is left out: the caller typed it and already has it.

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
            do (loop for block across (message-content message)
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
                                :arguments (content-block-arguments block)))
                          (:tool-result
                           (row :kind :tool-result
                                :text (%tool-result-text block)
                                :is-error (not (null (content-block-error-p block)))))))))
    (nreverse rows)))
