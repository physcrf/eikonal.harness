;;;; host-ops.lisp --- the value helpers and limits the host ops share
;;;;
;;;; Port of the pure helpers of
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts': the mods API
;;;; version, the byte ceilings, the `mcp__<plugin>__<tool>' name, and the
;;;; projections that turn harness values into Claude Code's shapes (a tool call's
;;;; result, a session's messages, an entry's kind and size).
;;;;
;;;; Differences from the original:
;;;;;
;;;;   The projections answer string-keyed plists
;;;;     `ToolCallResult', `SessionMessage', and `FsEntry' are wire values, so their
;;;;     members keep the JSON names here.
;;;;   `argumentsOf' is JSON.parse plus RECORD
;;;;     A truncated or malformed argument string is an empty input, which is what
;;;;     the original's catch documents.
;;;;   The op table itself is not ported
;;;;     Each op core maps onto a harness service; that table belongs with the
;;;;     bridge that composes them, not with these shapes.  See log.md.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +mods-api-version+
  (list "version" "claude-code-mods/0.1" "engine" "deepseek-harness")
  "The version `$.session.version()' reports.")

(defparameter +fs-max-bytes+ (* 4 1024 1024)
  "Largest file `$.fs' reads or writes, Claude Code's own limit.")

(defparameter +store-max-bytes+ (* 4 1024 1024)
  "Largest JSON a plugin's `$.store' holds in total, Claude Code's own limit.")

(defparameter +process-output-max-bytes+ (* 1024 1024)
  "Largest stdout or stderr `$.process.run' keeps.")

(defparameter +http-max-bytes+ (* 4 1024 1024)
  "Largest response body `$.http.fetch' returns.")

(defun mod-tool-name (plugin tool)
  "The name the model sees for a mod-registered tool: `mcp__<plugin>__<tool>'."
  (format nil "mcp__~a__~a" plugin tool))

(defun registered-name-p (name)
  "Whether NAME is one a mod may register: letters, digits, `_' and `-', 1..64."
  (and (stringp name)
       (plusp (length name))
       (<= (length name) 64)
       (every (lambda (character)
                (or (alphanumericp character)
                    (char= character #\_)
                    (char= character #\-)))
              name)))

(defun block-field (block name)
  "NAME's value in BLOCK, whether the block is a wire object or this port's plist.

Content blocks cross two spellings: a durable or provider block is a wire object
keyed by field names, while the port's own renderers answer plists keyed by
keywords.  One reader accepts both, which is what keeps a tool's own result and a
logged message readable by the same code."
  (multiple-value-bind (value present) (json-object-field block name)
    (let ((resolved (if present value (getf block (intern (string-upcase name) :keyword)))))
      ;; A closed-union tag is a keyword in this port and a string upstream; the
      ;; reader answers the wire spelling so a comparison works either way.
      (if (keywordp resolved) (string-downcase (symbol-name resolved)) resolved))))

(defun text-of (content)
  "CONTENT's text blocks joined, which is what Claude Code's shapes carry."
  (with-output-to-string (out)
    (loop for block across (or content #())
          when (equal (block-field block "type") "text")
            do (write-string (or (block-field block "text") "") out))))

(defun tool-call-result-of (content is-error)
  "One tool outcome projected onto Claude Code's `tool.call' result.

Answers `(\"result\" …)' with `\"isError\" t' on a failure."
  (append (list "result" (text-of content))
          (when is-error (list "isError" t))))

(defun arguments-of (raw)
  "The model's raw JSON ARGUMENTS as an object; an unparsable string is empty.

A truncated or malformed tool call keeps its id and name; its input is unknown."
  (if (and (stringp raw) (plusp (length raw)))
      (handler-case (record (json-parse raw))
        (error () +empty-object+))
      +empty-object+))

(defun %block-kind (block)
  (block-field block "type"))

(defun session-messages (messages aliases)
  "MESSAGES projected onto Claude Code's `session.messages()' shape.

Only user and assistant messages are listed; each carries its text and its tool
calls with the mod-facing tool name."
  (let ((out '()))
    (dolist (message messages)
      (let ((role (getf message :role)))
        (when (member role '(:user :assistant))
          (let ((content (getf message :content)))
            (push (list "role" (string-downcase (symbol-name role))
                        "text" (text-of content)
                        "toolUses"
                        (coerce
                         (loop for block across (or content #())
                               when (equal (%block-kind block) "tool-call")
                                 collect (list "tool_use_id" (nth-value 0 (json-object-field block "id"))
                                               "tool" (tool-alias-to-mod
                                                       aliases
                                                       (or (nth-value 0 (json-object-field block "name")) ""))
                                               "input" (arguments-of
                                                        (nth-value 0 (json-object-field block "arguments")))))
                         'vector))
                  out)))))
    (nreverse out)))

(defun entry-kind (type)
  "Claude Code's entry kind for a filesystem TYPE: `file', `dir', or `other'."
  (cond ((equal type "file") "file")
        ((equal type "directory") "dir")
        (t "other")))

(defun entry-size (info)
  "INFO's size, or 0 where the provider reports none."
  (let ((size (nth-value 0 (json-object-field info "size"))))
    (if (numberp size) size 0)))
