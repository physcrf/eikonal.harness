;;;; bridge.lisp --- the bridge's configuration and a point runner
;;;;
;;;; Port of the loading half of `apply' in
;;;; `packages/experimental/hooks-claude-code/src/index.ts': validate the bridge's
;;;; configuration, read and parse one hook config file (warning about what it
;;;; skipped), and run one hook point through the shared runner.
;;;;
;;;; Differences from the original:
;;;;   The listeners are not registered
;;;;     `register-claude-hooks' needs the retained-subagent bookkeeping and the
;;;;     working-directory service; what is here is everything a listener needs:
;;;;     the resolved config, the parsed config, and one point's run.  See log.md.
;;;;   The clock is internal
;;;;     `GET-INTERNAL-REAL-TIME' in milliseconds stands in for
;;;;     `performance.now()'.

(in-package #:eikonal.harness.experimental.hooks-claude-code)

(defparameter +stderr-summary-max-chars+ 500
  "Default bound on a recorded stderr summary, in characters.")

(defstruct (claude-config (:constructor make-claude-config
                             (&key config-path plugin-root project-dir
                                   (default-timeout-ms 600000)
                                   (stderr-summary-max-chars +stderr-summary-max-chars+))))
  "The bridge's resolved configuration."
  (config-path nil :read-only t)
  (plugin-root nil :read-only t)
  (project-dir nil :read-only t)
  (default-timeout-ms 600000 :read-only t)
  (stderr-summary-max-chars +stderr-summary-max-chars+ :read-only t))

(defun %positive-integer-p (value)
  (and (integerp value) (plusp value)))

(defun resolve-claude-config (config)
  "Validate CONFIG and answer its resolved form.

CONFIG is a plist of `:config-path', optional `:plugin-root' and `:project-dir',
and optional `:default-timeout-ms' / `:stderr-summary-max-chars'."
  (let* ((path (getf config :config-path))
         (timeout (or (getf config :default-timeout-ms) 600000))
         (stderr (or (getf config :stderr-summary-max-chars) +stderr-summary-max-chars+)))
    (unless (and (stringp path) (plusp (length path)))
      (error "hooks-claude-code: configPath must be a non-empty string"))
    (unless (%positive-integer-p timeout)
      (error "hooks-claude-code: defaultTimeoutMs must be a positive integer"))
    (unless (%positive-integer-p stderr)
      (error "hooks-claude-code: stderrSummaryMaxChars must be a positive integer"))
    (make-claude-config :config-path path
                        :plugin-root (getf config :plugin-root)
                        :project-dir (getf config :project-dir)
                        :default-timeout-ms timeout
                        :stderr-summary-max-chars stderr)))

(defun %now-ms ()
  "A monotonically increasing millisecond clock."
  (round (* 1000 (get-internal-real-time)) internal-time-units-per-second))

(defun load-hook-config (warn config)
  "Read and parse CONFIG's file, answering the parsed config or NIL.

WARN is a function of a message; a read or parse failure warns and registers
nothing, as the original does."
  (handler-case
      (let* ((raw (json-parse (uiop:read-file-string
                               (claude-config-config-path config))))
             (parsed (parse-claude-code-config
                      raw
                      :plugin-root (claude-config-plugin-root config)
                      :project-dir (claude-config-project-dir config))))
        (dolist (skipped (parsed-claude-config-skipped parsed))
          (funcall warn (format nil "hooks-claude-code: skipping unsupported ~s hook on ~a (only command hooks run)"
                                (skipped-hook-type skipped)
                                (skipped-hook-event skipped))))
        parsed)
    (error (condition)
      (funcall warn (format nil "hooks-claude-code: could not load hook config ~s: ~a — no hooks registered"
                            (claude-config-config-path config) condition))
      nil)))

(defun run-claude-point (executor parsed config point query payload options)
  "Run POINT's hooks and answer the merged outcome.

EXECUTOR is the shell executor; OPTIONS carries `:signal', `:session', `:turn',
`:workdir', and `:warn', straight through to the shared runner."
  (run-hook-point (hooks-for-event (parsed-claude-config-config parsed) point)
                  point query :claude-code payload
                  (list :executor executor
                        :now #'%now-ms
                        :default-timeout-ms (claude-config-default-timeout-ms config)
                        :trailing-newline t
                        :signal (getf options :signal)
                        :session (getf options :session)
                        :turn (getf options :turn)
                        :handler-id #'next-handler-id
                        :workdir (getf options :workdir)
                        :project-dir (or (claude-config-project-dir config)
                                         (getf options :workdir))
                        :warn (getf options :warn)
                        :stderr-summary-max-chars
                        (claude-config-stderr-summary-max-chars config))))

;;; ---------------------------------------------------------------------------
;;; Listener registration
;;; ---------------------------------------------------------------------------

(defun %session-of (exec)
  "EXEC's session, when its agent has one."
  (let ((agent (getf exec :agent)))
    (when agent
      (eikonal.harness.core.agent:agent-session agent))))

(defun register-claude-hooks (ctx config executor)
  "Install the interception listeners on CTX, answering their disposers.

EXECUTOR is the shell executor the hooks run through.  The four wired points are
PreToolUse, PostToolUse, UserPromptSubmit, and Stop; the subagent points need
retained-child bookkeeping and are not registered."
  (let ((parsed (load-hook-config (lambda (message) (declare (ignore message)) nil) config)))
    (unless parsed
      (return-from register-claude-hooks '()))
    ;; `warn' is a CL name; the sink is called `sink' here.
    (flet ((sink (message)
             (declare (ignore message))
             nil))
      (append
       (%register-subagent-points ctx config executor parsed
                                  (make-subagent-retention)
                                  #'sink)
      (list
       ;; PreToolUse: the matcher subject is the tool name.
       (cordis:context-on ctx 'tools/pre-execute
         (lambda (exec next)
           (let ((session (%session-of exec)))
             (let ((merged (run-claude-point
                            executor parsed config "PreToolUse" (getf exec :name)
                            (pre-tool-payload (and session (eikonal.harness.core.session:session-id session))
                                              (getf exec :name)
                                              (getf exec :arguments)
                                              (getf exec :call-id))
                            (list :signal (getf exec :signal)
                                  :session session
                                  :turn (getf exec :turn)
                                  :workdir (getf exec :directory)
                                  :warn #'sink))))
               (pre-tool-decision merged (funcall next))))))
       ;; PostToolUse: the same subject, with the tool's result text.
       (cordis:context-on ctx 'tools/post-execute
         (lambda (exec result next)
           (let ((session (%session-of exec)))
             (let ((merged (run-claude-point
                            executor parsed config "PostToolUse" (getf exec :name)
                            (post-tool-payload (and session (eikonal.harness.core.session:session-id session))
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
       ;; UserPromptSubmit: the prompt text is the payload; no matcher subject.
       (cordis:context-on ctx 'agent/pre-step
         (lambda (payload next)
           (let* ((messages (getf payload :messages))
                  (agent (getf payload :agent))
                  (session (and agent (eikonal.harness.core.agent:agent-session agent)))
                  (content (if (null messages)
                               #()
                               (reduce (lambda (accumulator message)
                                         (concatenate 'vector accumulator
                                                      (or (getf message :content) #())))
                                       messages :initial-value #()))))
             (let ((merged (run-claude-point
                            executor parsed config "UserPromptSubmit" ""
                            (prompt-payload (and session (eikonal.harness.core.session:session-id session))
                                            content)
                            (list :signal (getf payload :signal)
                                  :session session
                                  :turn (getf payload :turn)
                                  :workdir nil
                                  :warn #'sink))))
               (pre-step-decision merged (funcall next))))))
       ;; Stop: a blocking hook steers the stopping turn.
       (cordis:context-on ctx 'agent/turn-stopping
         (lambda (payload)
           (let* ((agent (getf payload :agent))
                  (session (and agent (eikonal.harness.core.agent:agent-session agent)))
                  (merged (run-claude-point
                           executor parsed config "Stop" ""
                           (stop-payload (and session (eikonal.harness.core.session:session-id session)))
                           (list :signal (getf payload :signal)
                                 :session session
                                 :turn (getf payload :turn)
                                 :workdir nil
                                 :warn #'sink))))
             (let ((text (stop-steering-text merged)))
               (when (and text agent)
                 (eikonal.harness.core.agent:agent-steer
                  agent
                  (list :role :user
                        :source (list :kind +context-source+)
                        :content (vector (list :type :text :text text))))))
             nil))))))))

;;; ---------------------------------------------------------------------------
;;; Subagent points
;;; ---------------------------------------------------------------------------

(defstruct (subagent-retention (:constructor make-subagent-retention ()))
  "A run id to the child agent retained through its paired end.

The start edge is the only one that guarantees registry access, so the child is
kept until its stop edge; every retained entry relies on that paired end."
  (children (make-hash-table :test #'equal)))

(defun %child-agent (ctx run)
  "RUN's child agent from the agents registry, when one is registered."
  (let ((registry (cordis:context-get ctx 'eikonal.harness.core.agent:+agents-service-name+)))
    (and registry
         (handler-case (eikonal.harness.core.agent:agent-registry-get registry (getf run :id))
           (error () nil)))))

(defun %register-subagent-points (ctx config executor parsed retention sink)
  "The two subagent listeners, retaining each child through its paired end."
  (list
   (cordis:context-on ctx 'subagent/start
     (lambda (info)
       (let* ((child (%child-agent ctx info))
              (session (and child (eikonal.harness.core.agent:agent-session child))))
         (when child
           (setf (gethash (getf info :run-id) (subagent-retention-children retention)) child))
         (let ((merged (run-claude-point
                        executor parsed config "SubagentStart" +subagent-type+
                        (subagent-payload "SubagentStart"
                                          (and session (eikonal.harness.core.session:session-id session))
                                          (getf info :id))
                        (list :signal nil :session session :warn sink))))
           (let ((message (context-message merged)))
             (when (and message child)
               (eikonal.harness.core.agent:agent-inject child message))))
         nil)))
   (cordis:context-on ctx 'subagent/end
     (lambda (info)
       (let* ((retained (gethash (getf info :run-id) (subagent-retention-children retention)))
              (child (or retained (%child-agent ctx info)))
              (session (and child (eikonal.harness.core.agent:agent-session child))))
         (remhash (getf info :run-id) (subagent-retention-children retention))
         (run-claude-point executor parsed config "SubagentStop" +subagent-type+
                           (subagent-payload "SubagentStop"
                                             (and session (eikonal.harness.core.session:session-id session))
                                             (getf info :id))
                           (list :signal nil :session session :warn sink))
         nil)))))
