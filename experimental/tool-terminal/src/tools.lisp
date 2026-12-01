;;;; tools.lisp --- the six model-facing persistent terminal tools
;;;;
;;;; Port of `packages/experimental/tool-terminal/src/index.ts': the tool
;;;; definitions (names, descriptions, parameters, output schemas), the plugin's
;;;; configuration, the prompt guidance, and the execute paths that call the
;;;; terminals service.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The tools delegate to the terminals seam
;;;;     `ctx.terminals.spawn/send/read/signal/kill/list' are TERMINAL-SPAWN,
;;;;     TERMINAL-START-SEND, TERMINAL-READ, TERMINAL-SIGNAL, TERMINAL-KILL, and
;;;;     TERMINAL-LIST over the service the plugin injects.
;;;;   A background send is refused
;;;;     `run_in_background' needs the jobs service; without it the tool answers the
;;;;     same refusal the original states when jobs is absent.
;;;;   A foreground send is synchronous
;;;;     `startSend(...).done' is a promise; here the operation's DONE blocks.
;;;;   Values use the wire names
;;;;     `sessionId', `motd', `waitReason', and the rest keep their JSON spelling,
;;;;     because an output schema's property names are strings.

(in-package #:eikonal.harness.experimental.tool-terminal)

(defparameter +default-max-result-bytes+ (* 256 1024)
  "Default cap for one complete model-facing terminal result.")

(alexandria:define-constant +min-max-result-bytes+ 64
  :test #'equalp
  :documentation "Smallest cap that preserves registry-issued PTY and job ids in creation acknowledgements.")

(alexandria:define-constant +terminal-prompt-text+ "Use a terminal session only when work needs persistent terminal state or interactive stdin; prefer shell/read/write/edit for bounded one-shot operations. Track every terminal session id and close sessions that no longer matter. An inferred_idle or timeout result does not prove the foreground command exited."
  :test #'equalp
  :documentation "The prompt section's guidance.")

(defstruct (terminal-tools-config
            (:constructor make-terminal-tools-config
                (&key (enable-run-in-background t)
                      (max-result-bytes +default-max-result-bytes+))))
  "The tools' resolved configuration."
  (enable-run-in-background t :read-only t)
  (max-result-bytes +default-max-result-bytes+ :read-only t))

(defun resolve-terminal-tools-config (config)
  "Validate CONFIG and answer its resolved form.

MAX-RESULT-BYTES must be a safe integer of at least +MIN-MAX-RESULT-BYTES+."
  (let* ((enabled (if (member :enable-run-in-background config)
                      (getf config :enable-run-in-background)
                      t))
         (max-bytes (or (getf config :max-result-bytes) +default-max-result-bytes+)))
    (unless (and (integerp max-bytes)
                 (plusp max-bytes)
                 (<= max-bytes 9007199254740991)
                 (>= max-bytes +min-max-result-bytes+))
      (error 'simple-error
             :format-control "tool-terminal: maxResultBytes must be a safe integer of at least ~a"
             :format-arguments (list +min-max-result-bytes+)))
    (make-terminal-tools-config :enable-run-in-background (and enabled t)
                                :max-result-bytes max-bytes)))

(defun %require-agent (agent)
  (or agent (error "terminal tools require an initiating agent")))

(defun %session-id (arguments)
  (let ((value (nth-value 0 (json-object-field arguments "sessionId"))))
    (unless (and (stringp value) (plusp (length value)))
      (error "sessionId must be a non-empty string"))
    value))

(defun %text (text max-bytes)
  (vector (list :type :text :text (bound-terminal-text text max-bytes))))

(defun %text-result (text max-bytes)
  (%text text max-bytes))

(defun %raw-content-text (content)
  "CONTENT's single text block's text, or NIL when it is not exactly one text block."
  (when (and (vectorp content) (= 1 (length content)))
    (let ((block (aref content 0)))
      (when (equal (nth-value 0 (json-object-field block "type")) "text")
        (nth-value 0 (json-object-field block "text"))))))

(defun %finalize-content (max-bytes)
  "The tool pipeline's last-mile transform: bound a single text block."
  (lambda (exec result)
    (declare (ignore exec))
    (let ((raw (%raw-content-text (getf result :content))))
      (when raw
        (%text raw max-bytes)))))

(defun %session-status-plist (status)
  "The seam's status as the wire object the schemas describe."
  (if (eq (getf status :kind) :running)
      (list "kind" "running")
      (list "kind" "exited"
            "exitCode" (getf status :exit-code)
            "signal" (getf status :signal))))

(defun %snapshot-of (snapshot)
  (list "sessionId" (terminal-session-snapshot-session-id snapshot)
        "name" (terminal-session-snapshot-name snapshot)
        "type" (terminal-session-snapshot-type snapshot)
        "pid" (terminal-session-snapshot-pid snapshot)
        "status" (%session-status-plist (terminal-session-snapshot-status snapshot))))

;;; ---------------------------------------------------------------------------
;;; The tools
;;; ---------------------------------------------------------------------------

(defun %terminal-open-tool (ctx config)
  (define-tool
    (list :name "terminal_open"
          :description "Create a persistent, owner-isolated terminal session from a registered backend type. Use this for shell or REPL state that must survive across tool calls."
          :parameters
          (list "type" (list "type" "string" "required" t
                             "description" "Registered terminal backend type, usually \"shell\".")
                "name" (list "type" "string"
                             "description" "Optional owner-local display name such as \"main\" or \"gdb\".")
                "cwd" (list "type" "string"
                            "description" "Initial working directory, relative to the Session current directory when not absolute."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "sessionId" (list "type" "string" "required" t)
                                    "name" (list "type" "string")
                                    "type" (list "type" "string" "required" t)
                                    "pid" (list "type" "integer")
                                    "status" (list "type" "object" "required" t
                                                   "additionalProperties" nil)
                                    "motd" (list "type" "string" "required" t)))
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (%text (render-spawn (list :session-id (getf value "sessionId")
                                                             :name (getf value "name")
                                                             :type (getf value "type")
                                                             :motd (getf value "motd"))
                                                       (terminal-tools-config-max-result-bytes config))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (let ((type (nth-value 0 (json-object-field arguments "type"))))
              (unless (and (stringp type) (plusp (length type)))
                (error "type must be a non-empty string"))
              (let* ((owner (%require-agent (execution-agent exec)))
                     (cwd (working-directory-service-ensure
                           (%terminals-working-directory ctx) owner
                           :signal (execution-signal exec)))
                     (requested (nth-value 0 (json-object-field arguments "cwd")))
                     (spawn-result (terminal-spawn
                                    (%terminals ctx) owner
                                    (list :type type
                                          :name (nth-value 0 (json-object-field arguments "name"))
                                          :cwd (if requested
                                                   (uiop:subpathname* (uiop:parse-unix-namestring cwd)
                                                                      (uiop:parse-unix-namestring requested))
                                                   cwd))
                                    (execution-signal exec))))
                (list "sessionId" (terminal-session-snapshot-session-id spawn-result)
                      "name" (terminal-session-snapshot-name spawn-result)
                      "type" (terminal-session-snapshot-type spawn-result)
                      "pid" (terminal-session-snapshot-pid spawn-result)
                      "status" (%session-status-plist (terminal-session-snapshot-status spawn-result))
                      "motd" (terminal-spawn-result-motd spawn-result)))))
          :present-call (lambda (arguments)
                          (list :card "generic"
                                :title (format nil "Open terminal ~a"
                                               (or (nth-value 0 (json-object-field arguments "name"))
                                                   (nth-value 0 (json-object-field arguments "type"))))
                                :kind "execute")))))

(defun %terminal-send-tool (ctx config)
  (define-tool
    (list :name "terminal_send"
          :description (concatenate 'string
                                    "Send text to a persistent terminal. By default Enter is submitted and the call waits for a prompt, stdin wait, output silence, timeout, or session exit."
                                    (when (terminal-tools-config-enable-run-in-background config)
                                      " Background mode returns a job id for job_output/job_kill."))
          :parameters
          (list "sessionId" (list "type" "string" "required" t
                                  "description" "Terminal session id returned by terminal_open or terminal_list.")
                "text" (list "type" "string" "required" t
                             "description" "UTF-8 text to write to the terminal.")
                "submit" (list "type" "boolean"
                               "description" "Submit Enter after text (default true). Set false for control characters or incomplete REPL input.")
                "run_in_background" (list "type" "boolean"
                                          "description" "Return a job id immediately; collect with job_output or stop with job_kill."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "kind" (list "type" "string" "required" t)
                                    "viewport" (list "type" "string")
                                    "waitReason" (list "type" "string")
                                    "sessionStatus" (list "type" "object"
                                                         "additionalProperties" nil)
                                    "truncated" (list "type" "boolean")))
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (%text (if (equal (getf value "kind") "background")
                                             (format nil "started background job ~a"
                                                     (getf value "jobId"))
                                             (render-send (list :viewport (getf value "viewport")
                                                                :wait-reason (getf value "waitReason")
                                                                :session-status
                                                                (let ((status (getf value "sessionStatus")))
                                                                  (list :kind (if (equal (getf status "kind") "running")
                                                                                  :running :exited)
                                                                        :exit-code (getf status "exitCode")
                                                                        :signal (getf status "signal")))
                                                                :truncated (getf value "truncated"))
                                                          (terminal-tools-config-max-result-bytes config)))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (let* ((owner (%require-agent (execution-agent exec)))
                   (id (%session-id arguments))
                   (text (nth-value 0 (json-object-field arguments "text")))
                   (submit (let ((value (nth-value 0 (json-object-field arguments "submit"))))
                             (if (null value) t value))))
              (when (nth-value 0 (json-object-field arguments "run_in_background"))
                (if (terminal-tools-config-enable-run-in-background config)
                    (error "background terminal sends require the jobs service")
                    (error "background terminal sends are disabled by tool-terminal configuration")))
              (let* ((operation (terminal-start-send
                                 (%terminals ctx) owner id
                                 (list :text (or text "") :submit submit
                                       :signal (execution-signal exec))))
                     (result (terminal-send-operation-done operation)))
                (when (and (execution-signal exec)
                           (eikonal.harness.util.timeout:abort-signal-aborted-p (execution-signal exec)))
                  (error "terminal send aborted"))
                (list "kind" "foreground"
                      "viewport" (terminal-send-result-viewport result)
                      "waitReason" (string-downcase (symbol-name (terminal-send-result-wait-reason result)))
                      "sessionStatus" (%session-status-plist (terminal-send-result-session-status result))
                      "truncated" (terminal-send-result-truncated result)))))
          :present-call (lambda (arguments)
                          (list :card "terminal"
                                :title (or (nth-value 0 (json-object-field arguments "text")) "(send input)")
                                :description (format nil "Terminal ~a"
                                                     (nth-value 0 (json-object-field arguments "sessionId"))))))))

(defun %terminal-read-tool (ctx config)
  (define-tool
    (list :name "terminal_read"
          :description "Read a bounded page of retained output from a persistent terminal without sending input."
          :parameters
          (list "sessionId" (list "type" "string" "required" t "description" "Terminal session id.")
                "offset" (list "type" "number" "description" "Newest-relative line offset (default 0).")
                "count" (list "type" "number" "description" "Requested line count (default 500; backend caps apply)."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "text" (list "type" "string" "required" t)
                                    "totalLines" (list "type" "integer" "required" t)
                                    "lineBegin" (list "type" "integer" "required" t)
                                    "lineEnd" (list "type" "integer" "required" t)
                                    "truncated" (list "type" "boolean" "required" t)))
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (%text (render-read (list :text (getf value "text")
                                                            :total-lines (getf value "totalLines")
                                                            :line-begin (getf value "lineBegin")
                                                            :line-end (getf value "lineEnd")
                                                            :truncated (getf value "truncated"))
                                                      (terminal-tools-config-max-result-bytes config))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (let ((result (terminal-read
                           (%terminals ctx) (%require-agent (execution-agent exec)) (%session-id arguments)
                           (list :offset (nth-value 0 (json-object-field arguments "offset"))
                                 :count (nth-value 0 (json-object-field arguments "count"))))))
              (list "text" (terminal-read-result-text result)
                    "totalLines" (terminal-read-result-total-lines result)
                    "lineBegin" (terminal-read-result-line-begin result)
                    "lineEnd" (terminal-read-result-line-end result)
                    "truncated" (terminal-read-result-truncated result))))
          :present-call (lambda (arguments)
                          (list :card "generic"
                                :title (format nil "Read terminal ~a"
                                               (nth-value 0 (json-object-field arguments "sessionId")))
                                :kind "read" :raw-input arguments)))))

(defun %terminal-signal-tool (ctx config)
  (define-tool
    (list :name "terminal_signal"
          :description "Send an allowed signal to the current foreground process group of a persistent terminal."
          :parameters
          (list "sessionId" (list "type" "string" "required" t "description" "Terminal session id.")
                "signal" (list "type" "string" "required" t
                               "enum" (vector "SIGINT" "SIGTERM" "SIGKILL" "SIGTSTP" "SIGHUP")
                               "description" "Signal to deliver. Shell-targeted SIGKILL is rejected; use terminal_close."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "delivered" (list "type" "boolean" "required" t)
                                    "targetPgid" (list "type" "integer" "required" t)))
                        :render (lambda (args value)
                                  (%text (format nil "delivered ~a to foreground process group ~a"
                                                 (nth-value 0 (json-object-field args "signal"))
                                                 (getf value "targetPgid"))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (let ((result (terminal-signal (%terminals ctx) (%require-agent (execution-agent exec))
                                           (%session-id arguments)
                                           (nth-value 0 (json-object-field arguments "signal")))))
              (list "delivered" (terminal-signal-result-delivered result)
                    "targetPgid" (terminal-signal-result-target-pgid result))))
          :present-call (lambda (arguments)
                          (list :card "generic"
                                :title (format nil "Signal terminal ~a"
                                               (nth-value 0 (json-object-field arguments "sessionId")))
                                :kind "execute" :raw-input arguments)))))

(defun %terminal-close-tool (ctx config)
  (define-tool
    (list :name "terminal_close"
          :description "Close one persistent terminal and wait until its captured owned process tree is gone."
          :parameters
          (list "sessionId" (list "type" "string" "required" t "description" "Terminal session id."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "sessionId" (list "type" "string" "required" t)
                                    "outcome" (list "type" "string" "required" t
                                                    "enum" (vector "closed" "already-closing"))))
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (%text (if (equal (getf value "outcome") "closed")
                                             (format nil "closed terminal session ~a" (getf value "sessionId"))
                                             (format nil "terminal session ~a was already closing"
                                                     (getf value "sessionId")))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (let* ((id (%session-id arguments))
                   (closed (terminal-kill (%terminals ctx) (%require-agent (execution-agent exec)) id)))
              (list "sessionId" id
                    "outcome" (if closed "closed" "already-closing"))))
          :present-call (lambda (arguments)
                          (list :card "generic"
                                :title (format nil "Close terminal ~a"
                                               (nth-value 0 (json-object-field arguments "sessionId")))
                                :kind "delete")))))

(defun %terminal-list-tool (ctx config)
  (define-tool
    (list :name "terminal_list"
          :description "List persistent terminal sessions owned by the current agent."
          :parameters +empty-object+
          :output (list :schema
                        (list "type" "array"
                              "items" (list "type" "object" "additionalProperties" nil
                                            "properties"
                                            (list "sessionId" (list "type" "string" "required" t)
                                                  "name" (list "type" "string")
                                                  "type" (list "type" "string" "required" t)
                                                  "pid" (list "type" "integer")
                                                  "status" (list "type" "object" "required" t
                                                   "additionalProperties" nil))))
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (%text (render-list (coerce value 'vector)
                                                      (terminal-tools-config-max-result-bytes config))
                                         (terminal-tools-config-max-result-bytes config))))
          :finalize-content (%finalize-content (terminal-tools-config-max-result-bytes config))
          :execute
          (lambda (arguments exec)
            (declare (ignore arguments))
            (coerce (loop for snapshot in (terminal-list (%terminals ctx)
                                                         (%require-agent (execution-agent exec)))
                          collect (%snapshot-of snapshot))
                    'vector))
          :present-call (lambda (arguments)
                          (declare (ignore arguments))
                          (list :card "generic" :title "List terminal sessions" :kind "read")))))

(defun terminal-tool-builders ()
  "The six tool builders, in registration order."
  (list #'%terminal-open-tool #'%terminal-send-tool #'%terminal-read-tool
        #'%terminal-signal-tool #'%terminal-close-tool #'%terminal-list-tool))

(defun %terminals (ctx)
  (cordis:context-get
   (loop for current = ctx then (cordis:context-parent current)
         while (and current (cordis:context-parent current))
         finally (return current))
   +terminals-service-name+))

(defun %optional-service (ctx name)
  "The service NAME as CTX reads it opportunistically, or NIL when none provides it.

Read from the reflection store, the same reading EIKONAL.HARNESS.CORE.AGENT-LOOP
and EIKONAL.HARNESS.LLM.LLM make: a service a sibling plugin provided is visible
there, while a fiber-chain CONTEXT-GET would miss it and signal for an unprovided
name."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx name))

(defun %terminals-working-directory (ctx)
  (%optional-service ctx +working-directory-service-name+))

(defun register-terminal-tools (ctx config)
  "Register all six terminal tools and the prompt guidance."
  (let ((resolved (resolve-terminal-tools-config config))
        (tools (cordis:context-get ctx +tool-runtime-service-name+)))
    (dolist (builder (terminal-tool-builders))
      (tool-runtime-register tools ctx (funcall builder ctx resolved)))
    (let ((prompts (%optional-service ctx +system-prompt-service-name+)))
      (when prompts
        (system-prompt-section prompts ctx
                               (list :name "tool:pty"
                                     :order (system-prompt-get-section-order prompts "TOOL_PTY")
                                     :text +terminal-prompt-text+))))
    nil))

(cordis:defplugin-class tool-terminal () ()
  :inject (list +terminals-service-name+ +tool-runtime-service-name+))

(defmethod cordis:activate ((plugin tool-terminal) scope)
  "Register the six persistent terminal tools and their guidance."
  (declare (ignore scope))
  (register-terminal-tools (cordis:lifecycle-plugin-ctx plugin)
                           (cordis:lifecycle-plugin-config plugin))
  nil)
