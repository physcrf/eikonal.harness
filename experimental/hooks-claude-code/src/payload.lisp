;;;; payload.lisp --- the JSON payloads and environment a Claude Code hook sees
;;;;
;;;; Port of the payload builders and helper functions in
;;;; `packages/experimental/hooks-claude-code/src/index.ts': the base identity
;;;; every payload carries, the per-event additions, the text flattening of content
;;;; blocks, and the stable per-handler id that correlates an invoked/result pair.
;;;;
;;;; Differences from the original:
;;;;   Payloads are aligned plists
;;;;     A JSON object in this port is a string-keyed plist built from an alist so
;;;;     the member order is the original's literal order and the writer emits it
;;;;     as written.
;;;;   The session id and directory come from the caller
;;;;     The persistence seam exposes no transcript path, so the original keeps
;;;;     that field empty; the agent's session id and current directory are passed
;;;;     in rather than read from the agent object.

(in-package #:eikonal.harness.experimental.hooks-claude-code)

(defparameter +subagent-type+ "general-purpose"
  "The CC-default agent type a SubagentStart/SubagentStop payload states.")

(defparameter +context-source+
  "hooks-claude-code"
  "The `kind' stamped on every context this bridge injects.")

(defvar *handler-counter* 0
  "The per-point invocation counter the handler id is built from.")

(defun next-handler-id (point)
  "A stable per-handler id: `claude-code:<point>:<n>'."
  (format nil "claude-code:~a:~a" point (incf *handler-counter*)))

(defun %block-field (block key)
  "BLOCK's member KEY, reading the keyword and string spellings alike.

A content block reaches a bridge as a wire object with string keys, and a
composition that built one itself uses keyword keys; both name the same member."
  (cond
    ;; Name the member by comparing symbol names case-insensitively: an image with
    ;; a case-preserving readtable reads `:text' and `"text"' as different cases,
    ;; so GETF on a freshly interned keyword would miss.
    ((and (consp block) (not (stringp block)))
     (loop for (name value) on block by #'cddr
           when (and name (string-equal (string name) key))
             return value))
    (t (json-object-field block key))))

(defun blocks-to-text (content)
  "The text content blocks of CONTENT, concatenated.

CONTENT is a vector of wire blocks; only `:type :text' blocks contribute, which is
the common case a hook payload carries."
  (with-output-to-string (out)
    (loop for block across content
          when (let ((type (%block-field block "type")))
                 (or (eq type :text) (equal type "text")))
            do (write-string (or (%block-field block "text") "") out))))

(defun base-payload (session-id event)
  "The identity every payload carries.

TRANSCRIPT-PATH stays empty: the persistence seam exposes no artifact path, which
is a durable consumer gap the original records too."
  (list "session_id" (or session-id "")
        "transcript_path" ""
        "hook_event_name" event))

(defun session-start-payload (session-id source)
  (append (base-payload session-id "SessionStart")
          (list "source" source)))

(defun prompt-payload (session-id content)
  (append (base-payload session-id "UserPromptSubmit")
          (list "prompt" (blocks-to-text content))))

(defun pre-tool-payload (session-id tool-name arguments call-id)
  (append (base-payload session-id "PreToolUse")
          (list "tool_name" tool-name
                "tool_input" (or arguments +empty-object+)
                "tool_use_id" call-id)))

(defun post-tool-payload (session-id tool-name arguments call-id result-content)
  (append (base-payload session-id "PostToolUse")
          (list "tool_name" tool-name
                "tool_input" (or arguments +empty-object+)
                "tool_use_id" call-id
                "tool_response" (blocks-to-text result-content))))

(defun stop-payload (session-id)
  (append (base-payload session-id "Stop")
          (list "stop_hook_active" nil)))

(defun subagent-payload (event child-session-id agent-id)
  "A SubagentStart/SubagentStop payload built from the child's identity, when known."
  (append (base-payload child-session-id event)
          (list "agent_id" agent-id
                "agent_type" +subagent-type+)
          (when (equal event "SubagentStop")
            (list "stop_hook_active" nil))))

(defun hook-environment (project-dir &key plugin-root)
  "The environment a hook process runs with.

CLAUDE_PROJECT_DIR is always exported, defaulting to the directory the hook runs
in, because common unmodified hooks reference it; the plugin root rides as its own
variable when configured."
  (append (list "CLAUDE_PROJECT_DIR" (or project-dir ""))
          (when plugin-root (list "CLAUDE_PLUGIN_ROOT" plugin-root))))
