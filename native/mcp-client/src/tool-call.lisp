;;;; tool-call.lisp --- the result contract of one MCP tool call
;;;;
;;;; Port of the result half of `createMcpToolDefinition' in
;;;; `packages/mcp/mcp-client/src/tools.ts': the canonical result the bridge keeps for
;;;; programmatic callers, the text render the native path shows, the output schema that
;;;; declares both, and the two refusals (a task-required tool and an `isError' result).
;;;;
;;;; Differences from the original:
;;;;   The result is a plist
;;;;     `(:content (BLOCK …) [:structured …])' is the original's `McpResult'.  A block keeps
;;;;     its wire member names, because it is the server's JSON, not the harness's.
;;;;   The refusals are conditions
;;;;     `MCP-TOOL-ERROR' carries the tool name and a message, which is what the tool runtime
;;;;     reports to the model.

(in-package #:eikonal.harness.native.mcp-client)

(define-condition mcp-tool-error (error)
  ((tool-name :initarg :tool-name :reader mcp-tool-error-tool-name)
   (message-text :initarg :message-text :reader mcp-tool-error-message))
  (:report (lambda (condition stream)
             (write-string (mcp-tool-error-message condition) stream))))

(defun task-required-refusal (raw-name)
  "The refusal a task-required MCP tool answers.

This bridge cannot drive the server's task protocol, so it says so rather than starting a
call whose completion it could never observe."
  (error 'mcp-tool-error
         :tool-name raw-name
         :message-text (format nil "Tool ~s requires task-based execution, which this bridge does not support"
                               raw-name)))

(defun mcp-output-schema (structured-schema)
  "The output schema that declares the canonical result.

`content' is always required; `structuredContent' is required only when the server declared
a structured schema, because otherwise a server is free to answer without one.  The object
refuses additional members: the bridge keeps exactly these two."
  (list "type" "object"
        "properties" (list "content" (list "type" "array" "items" (list :empty-object))
                           "structuredContent" (or structured-schema (list :empty-object)))
        "required" (if structured-schema
                       (vector "content" "structuredContent")
                       (vector "content"))
        "additionalProperties" nil))

(defun mcp-call-result (raw-name response)
  "RESPONSE normalized into the canonical result.

RESPONSE is the server's `tools/call' result: `(:content … [:structured-content …]
[:is-error T])'.  An `isError' result is the *tool* failing, so it is raised with the text the
server sent — the model must see it as a failed call, not as a successful answer that happens
to contain an apology."
  (let ((content (getf response :content)))
    ;; A string is a vector in Lisp, so the array check must exclude it explicitly.
    (unless (and (vectorp content) (not (stringp content)))
      (error 'mcp-tool-error
             :tool-name raw-name
             :message-text (format nil "Tool ~s returned an invalid MCP result: content must be an array"
                                   raw-name)))
    (when (getf response :is-error)
      (error 'mcp-tool-error
             :tool-name raw-name
             :message-text (extract-mcp-text content raw-name)))
    (append (list :content content)
            (when (getf response :structured-content)
              (list :structured (getf response :structured-content))))))

(defun render-mcp-result (value raw-name)
  "VALUE rendered as the one text block the native path shows."
  (list (list :type :text :text (extract-mcp-text (getf value :content) raw-name))))
