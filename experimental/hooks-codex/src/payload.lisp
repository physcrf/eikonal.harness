;;;; payload.lisp --- the JSON payloads a Codex hook sees
;;;;
;;;; Port of the payload builders in `packages/experimental/hooks-codex/src/index.ts':
;;;; Codex's snake_case payloads, with `model' on every event and `turn_id' on the
;;;; turn-scoped events.
;;;;
;;;; Differences from the original:
;;;;   Payloads are aligned plists
;;;;     A JSON object in this port is a string-keyed plist built from an alist so
;;;;     member order is the original's literal order.
;;;;   TRANSCRIPT-PATH is null, not empty
;;;;     Codex's dialect sends null where Claude Code sends an empty string; the
;;;;     original records the same durable consumer gap.
;;;;   The model and turn come from the caller
;;;;     `model' is the configured model name and `turn' the last committed turn,
;;;;     both passed in rather than read from a context projection.

(in-package #:eikonal.harness.experimental.hooks-codex)

(defparameter +context-source+ "hooks-codex"
  "The `kind' stamped on every context this bridge injects.")

(defparameter +permission-mode+ "default"
  "Codex's permission mode on every payload.")

(defvar *handler-counter* 0
  "The per-point invocation counter the handler id is built from.")

(defun next-handler-id (point)
  "A stable per-handler id: `codex:<point>:<n>'."
  (format nil "codex:~a:~a" point (incf *handler-counter*)))

(defun %block-field (block key)
  "BLOCK's member KEY, reading the keyword and string spellings alike.

The name is compared case-insensitively: an image with a case-preserving readtable
reads `:text' and `\"text\"' as different cases."
  (cond
    ((and (consp block) (not (stringp block)))
     (loop for (name value) on block by #'cddr
           when (and name (string-equal (string name) key))
             return value))
    (t (json-object-field block key))))

(defun blocks-to-text (content)
  "The text content blocks of CONTENT, concatenated."
  (with-output-to-string (out)
    (loop for block across content
          when (let ((type (%block-field block "type")))
                 (or (eq type :text) (equal type "text")))
            do (write-string (or (%block-field block "text") "") out))))

(defun base-payload (session-id event model)
  "The fields every Codex payload carries, without a turn id."
  (list "session_id" (or session-id "")
        "transcript_path" nil
        "hook_event_name" event
        "model" model
        "permission_mode" +permission-mode+))

(defun turn-base-payload (session-id event model turn)
  "BASE plus the `turn_id' the turn-scoped events carry."
  (append (base-payload session-id event model)
          (list "turn_id" (princ-to-string (or turn 0)))))

(defun command-of (arguments)
  "ARGUMENTS' `command' member when it is a string, else the empty string.

Codex's shell payload keeps the `{ command }' shape, so a hook sees the command
line rather than the whole tool input."
  (let ((command (%block-field arguments "command")))
    (if (stringp command) command "")))

(defun session-start-payload (session-id model source)
  (append (base-payload session-id "SessionStart" model)
          (list "source" source)))

(defun prompt-payload (session-id model turn content)
  (append (turn-base-payload session-id "UserPromptSubmit" model turn)
          (list "prompt" (blocks-to-text content))))

(defun pre-tool-payload (session-id model turn tool-name arguments call-id)
  (append (turn-base-payload session-id "PreToolUse" model turn)
          (list "tool_name" tool-name
                "tool_input" (list "command" (command-of arguments))
                "tool_use_id" call-id)))

(defun post-tool-payload (session-id model turn tool-name arguments call-id result-content)
  (append (turn-base-payload session-id "PostToolUse" model turn)
          (list "tool_name" tool-name
                "tool_input" (list "command" (command-of arguments))
                "tool_use_id" call-id
                "tool_response" (blocks-to-text result-content))))

(defun stop-payload (session-id model turn)
  (append (turn-base-payload session-id "Stop" model turn)
          (list "stop_hook_active" nil
                "last_assistant_message" nil)))
