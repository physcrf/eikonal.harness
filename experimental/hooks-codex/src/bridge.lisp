;;;; bridge.lisp --- the bridge's configuration and a point runner
;;;;
;;;; Port of the loading half of `apply' in
;;;; `packages/experimental/hooks-codex/src/index.ts': validate the bridge's
;;;; configuration, read and parse one hook config file (warning about what it
;;;; skipped), and run one hook point through the shared runner with Codex's
;;;; framing (`plainStdoutAsContext', no trailing newline on stdin).
;;;;
;;;; Differences from the original:
;;;;   The listeners are not registered
;;;;     `register-codex-hooks' needs the agent and tool interception surfaces a
;;;;     listener hangs off; what is here is everything one needs: the resolved
;;;;     config, the parsed config, and one point's run.  See log.md.
;;;;   The clock is internal
;;;;     `GET-INTERNAL-REAL-TIME' in milliseconds stands in for `performance.now()'.

(in-package #:eikonal.harness.experimental.hooks-codex)

(defparameter +stderr-summary-max-chars+ 500
  "Default bound on a recorded stderr summary, in characters.")

(defstruct (codex-config (:constructor make-codex-config
                          (&key config-path model (default-timeout-ms 600000)
                                (stderr-summary-max-chars +stderr-summary-max-chars+))))
  "The bridge's resolved configuration."
  (config-path nil :read-only t)
  (model "" :read-only t)
  (default-timeout-ms 600000 :read-only t)
  (stderr-summary-max-chars +stderr-summary-max-chars+ :read-only t))

(defun %positive-integer-p (value)
  (and (integerp value) (plusp value)))

(defun resolve-codex-config (config)
  "Validate CONFIG and answer its resolved form.

CONFIG is a plist of `:config-path', optional `:model', and optional
`:default-timeout-ms' / `:stderr-summary-max-chars'."
  (let* ((path (getf config :config-path))
         (timeout (or (getf config :default-timeout-ms) 600000))
         (stderr (or (getf config :stderr-summary-max-chars) +stderr-summary-max-chars+)))
    (unless (and (stringp path) (plusp (length path)))
      (error "hooks-codex: configPath must be a non-empty string"))
    (unless (%positive-integer-p timeout)
      (error "hooks-codex: defaultTimeoutMs must be a positive integer"))
    (unless (%positive-integer-p stderr)
      (error "hooks-codex: stderrSummaryMaxChars must be a positive integer"))
    (make-codex-config :config-path path
                       :model (or (getf config :model) "")
                       :default-timeout-ms timeout
                       :stderr-summary-max-chars stderr)))

(defun %now-ms ()
  "A monotonically increasing millisecond clock."
  (round (* 1000 (get-internal-real-time)) internal-time-units-per-second))

(defun load-codex-config (warn config)
  "Read and parse CONFIG's file, answering the parsed config or NIL.

WARN is a function of a message; a read or parse failure warns and registers
nothing, as the original does."
  (handler-case
      (let* ((raw (json-parse (uiop:read-file-string
                               (codex-config-config-path config))))
             (parsed (parse-codex-config raw)))
        (dolist (skipped (parsed-codex-config-skipped parsed))
          (funcall warn (format nil "hooks-codex: skipping ~a on ~a (only sync command hooks run)"
                                (skipped-codex-hook-reason skipped)
                                (skipped-codex-hook-event skipped))))
        parsed)
    (error (condition)
      (funcall warn (format nil "hooks-codex: could not load hook config ~s: ~a — no hooks registered"
                            (codex-config-config-path config) condition))
      nil)))

(defun run-codex-point (executor parsed config point query payload options)
  "Run POINT's hooks and answer the merged outcome.

OPTIONS carries `:signal', `:session', `:turn', `:workdir', and `:warn' through to
the shared runner, plus `:plain-stdout-as-context' for the events that render plain
stdout as context."
  (run-hook-point (codex-hooks-for-event (parsed-codex-config-config parsed) point)
                  point query :codex payload
                  (list :executor executor
                        :now #'%now-ms
                        :default-timeout-ms (codex-config-default-timeout-ms config)
                        ;; Codex writes stdin without a trailing newline.
                        :trailing-newline nil
                        :signal (getf options :signal)
                        :session (getf options :session)
                        :turn (getf options :turn)
                        :handler-id #'next-handler-id
                        :workdir (getf options :workdir)
                        :plain-stdout-as-context (getf options :plain-stdout-as-context)
                        :warn (getf options :warn)
                        :stderr-summary-max-chars
                        (codex-config-stderr-summary-max-chars config))))

;;; ---------------------------------------------------------------------------
;;; Listener registration
;;; ---------------------------------------------------------------------------

(defun %session-of (agent)
  (and agent (eikonal.harness.core.agent:agent-session agent)))

(defun register-codex-hooks (ctx config executor)
  "Install the interception listeners on CTX, answering their disposers.

EXECUTOR is the shell executor the hooks run through.  The wired points are
SessionStart (detached-shaped: context is injected after the run), PreToolUse,
PostToolUse, UserPromptSubmit, and Stop.  Codex honors no `ask' and a Stop hook
forces continuation."
  (let ((parsed (load-codex-config (lambda (message) (declare (ignore message)) nil) config)))
    (unless parsed
      (return-from register-codex-hooks '()))
    (flet ((sink (message)
             (declare (ignore message))
             nil))
      (list
       ;; SessionStart: clean plain stdout becomes injected context.
       (cordis:context-on ctx 'agent/created
         (lambda (payload)
           (let* ((agent (getf payload :agent))
                  (session (%session-of agent))
                  (merged (run-codex-point executor parsed config "SessionStart" ""
                                           (session-start-payload
                                            (and session (eikonal.harness.core.session:session-id session))
                                            (codex-config-model config)
                                            (or (getf payload :source) "startup"))
                                           (list :signal (getf payload :signal)
                                                 :plain-stdout-as-context t
                                                 :warn #'sink))))
             (let ((message (context-message merged)))
               (when (and message agent)
                 (eikonal.harness.core.agent:agent-inject agent message)))
             nil)))
       ;; PreToolUse: only a denial matters.
       (cordis:context-on ctx 'tools/pre-execute
         (lambda (exec next)
           (let ((session (%session-of (getf exec :agent))))
             (let ((merged (run-codex-point
                            executor parsed config "PreToolUse" (getf exec :name)
                            (pre-tool-payload (and session (eikonal.harness.core.session:session-id session))
                                              (codex-config-model config)
                                              (getf exec :turn)
                                              (getf exec :name)
                                              (getf exec :arguments)
                                              (getf exec :call-id))
                            (list :signal (getf exec :signal)
                                  :session session
                                  :turn (getf exec :turn)
                                  :workdir (getf exec :directory)
                                  :warn #'sink))))
               (pre-tool-decision merged (funcall next))))))
       ;; PostToolUse.
       (cordis:context-on ctx 'tools/post-execute
         (lambda (exec result next)
           (let ((session (%session-of (getf exec :agent))))
             (let ((merged (run-codex-point
                            executor parsed config "PostToolUse" (getf exec :name)
                            (post-tool-payload (and session (eikonal.harness.core.session:session-id session))
                                               (codex-config-model config)
                                               (getf exec :turn)
                                               (getf exec :name)
                                               (getf exec :arguments)
                                               (getf exec :call-id)
                                               (or (getf result :content) #()))
                            (list :signal (getf exec :signal)
                                  :session session
                                  :turn (getf exec :turn)
                                  :workdir (getf exec :directory)
                                  :warn #'sink))))
               (post-tool-decision merged (funcall next))))))
       ;; UserPromptSubmit: plain stdout becomes context too.
       (cordis:context-on ctx 'agent/pre-step
         (lambda (payload next)
           (let* ((messages (getf payload :messages))
                  (agent (getf payload :agent))
                  (session (%session-of agent))
                  (content (if (null messages)
                               #()
                               (reduce (lambda (accumulator message)
                                         (concatenate 'vector accumulator
                                                      (or (getf message :content) #())))
                                       messages :initial-value #()))))
             (let ((merged (run-codex-point executor parsed config "UserPromptSubmit" ""
                                            (prompt-payload (and session (eikonal.harness.core.session:session-id session))
                                                            (codex-config-model config)
                                                            (getf payload :turn)
                                                            content)
                                            (list :signal (getf payload :signal)
                                                  :session session
                                                  :turn (getf payload :turn)
                                                  :plain-stdout-as-context t
                                                  :warn #'sink))))
               (pre-step-decision merged (funcall next))))))
       ;; Stop: a blocking hook forces continuation.
       (cordis:context-on ctx 'agent/turn-stopping
         (lambda (payload)
           (let* ((agent (getf payload :agent))
                  (session (%session-of agent))
                  (merged (run-codex-point
                           executor parsed config "Stop" ""
                           (stop-payload (and session (eikonal.harness.core.session:session-id session))
                                         (codex-config-model config)
                                         (getf payload :turn))
                           (list :signal (getf payload :signal)
                                 :session session
                                 :turn (getf payload :turn)
                                 :warn #'sink))))
             (let ((text (stop-steering-text merged)))
               (when (and text agent)
                 (eikonal.harness.core.agent:agent-steer
                  agent
                  (list :role :user
                        :source (list :kind +context-source+)
                        :content (vector (list :type :text :text text))))))
             nil)))))))
