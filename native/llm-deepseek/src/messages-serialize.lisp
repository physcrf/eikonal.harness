;;;; messages-serialize.lisp --- harness history into DeepSeek Messages
;;;;
;;;; Port of `protocols/messages/serialize.ts`.  The Messages protocol differs
;;;; from chat completions in three ways that shape this file: content is always
;;;; an array of typed blocks rather than a string, system prompts are a top-level
;;;; field unless the route reads them in history, and every tool call must be
;;;; answered by the turn that follows it.
;;;;
;;;; The wire request this file builds, as a plist of string keys:
;;;;
;;;;   ("model" "…" "stream" t "max_tokens" 4096 "messages" #(MESSAGE…)
;;;;    "thinking" ("type" "enabled" | "disabled")
;;;;    ["output_config" ("effort" "low" | "high" | "max")] ["system" "…"]
;;;;    ["temperature" 0.5] ["stop_sequences" #("…")]
;;;;    ["tools" #(("name" "…" "description" "…" "input_schema" OBJECT)…)])
;;;;   message  ("role" "user" | "assistant" | "system" "content" #(BLOCK…))
;;;;   block    ("type" "text" "text" "…")
;;;;            ("type" "thinking" "thinking" "…" ["signature" "…"])
;;;;            ("type" "tool_use" "id" "…" "name" "…" "input" OBJECT)
;;;;            ("type" "tool_result" "tool_use_id" "…" "content" #(INPUT…)
;;;;             ["is_error" t])
;;;;            ("type" "image" "source" ("type" "base64" "media_type" "…"
;;;;              "data" "…"))
;;;;            ("type" "image" "source" ("type" "file" "file_id" "…"))
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The request shapes are documented here rather than in a file of their own
;;;;     `protocols/messages/types.ts` is types only, with no runtime export, so
;;;;     it is not ported — the same judgement that left `util/package-manifest`
;;;;     upstream.  The chat-completions types file earned a compilation unit
;;;;     because its response shapes need readers; this one describes only what
;;;;     is built here.
;;;;
;;;;   `is_error` is stated only when the tool result failed
;;;;     `block.isError === undefined ? {} : { is_error }` distinguishes a stated
;;;;     false from an absent one, and this port's durable block cannot: an absent
;;;;     key and one holding NIL read the same.  A failed call is stated and a
;;;;     successful one is omitted, which is what the provider reads either way.
;;;;
;;;;   An empty object is EIKONAL.HARNESS.UTIL.JSON's own value
;;;;     A tool input that is not an object is `{}` upstream and
;;;;     +EMPTY-OBJECT+ here, which is what keeps a tool called with no arguments
;;;;     from reaching the provider as null.
;;;;
;;;;   The request images are a table keyed by attachment id
;;;;     `images.get(id)` and `fileIds?.get(id)` are EQUAL hash tables here,
;;;;     because an attachment id is a string.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun %unsupported (description)
  "Refuse one shape the Messages protocol cannot represent."
  (error (eikonal.harness.native.llm:make-llm-error
          (format nil "DeepSeek Messages cannot represent ~a" description)
          "UNSUPPORTED_CONTENT")))

(defun %tool-input (raw)
  "The wire input object one historical tool call's argument string denotes.

An argument string that is not a JSON object — unparseable, an array, a scalar,
or a truncated fragment — becomes the empty object, because Messages cannot
represent it and the durable content stays unchanged."
  (let ((value (handler-case (eikonal.harness.util.json:json-parse raw) (error () nil))))
    (if (eikonal.harness.util.json:json-object-p value) value eikonal.harness.util.json:+empty-object+)))

(defun %assistant-blocks (message model on-replay-degrade)
  "The wire blocks one assistant MESSAGE contributes.

MODEL is the target model, because a thinking signature is not portable across
models, and ON-REPLAY-DEGRADE reports metadata that had to be discarded."
  (let ((replay (messages-read-replay message model on-replay-degrade)))
    (loop for block across (eikonal.harness.native.llm:message-content message)
          for index from 0
          collect (case (eikonal.harness.native.llm:content-block-type block)
                    (:text (list "type" "text"
                                 "text" (eikonal.harness.native.llm:content-block-text block)))
                    (:reasoning
                     (list* "type" "thinking"
                            "thinking" (eikonal.harness.native.llm:content-block-text block)
                            (let ((signature (and replay
                                                  (replay-block-signature (aref replay index)))))
                              (when signature (list "signature" signature)))))
                    (:tool-call (list "type" "tool_use"
                                      "id" (eikonal.harness.native.llm:content-block-id block)
                                      "name" (eikonal.harness.native.llm:content-block-name block)
                                      "input" (%tool-input
                                               (eikonal.harness.native.llm:content-block-arguments block))))
                    (t (%unsupported (format nil "assistant content ~(~a~)"
                                             (eikonal.harness.native.llm:content-block-type block))))))))

(defun %input-parts (blocks images access file-ids)
  "The wire input parts BLOCKS contributes, in order.

An image contributes its handle text first and then its own bytes or file
reference, so the model reads a description of what follows."
  (let ((parts '()))
    (loop for block across blocks
          do (cond ((eq (eikonal.harness.native.llm:content-block-type block) :text)
                    (let ((text (eikonal.harness.native.llm:content-block-text block)))
                      (when (plusp (length text))
                        (push (list "type" "text" "text" text) parts))))
                   ((eq (eikonal.harness.native.llm:content-block-type block) :image)
                    (let* ((ref (eikonal.harness.native.llm:content-block-attachment block))
                           (id (eikonal.harness.native.llm:attachment-ref-attachment-id ref))
                           (version (gethash id images))
                           (file-id (and file-ids (gethash id file-ids))))
                      (unless version
                        (error (eikonal.harness.native.llm:make-llm-error
                                "DeepSeek Messages request image is missing" "INVALID_REQUEST")))
                      (when (and file-ids (null file-id))
                        (error (eikonal.harness.native.llm:make-llm-error
                                "DeepSeek Messages request file id is missing" "INVALID_REQUEST")))
                      (push (list "type" "text"
                                  "text" (eikonal.harness.native.llm:request-image-handle-text
                                          ref version (funcall access ref)))
                            parts)
                      (push (if file-id
                                (list "type" "image"
                                      "source" (list "type" "file" "file_id" file-id))
                                (list "type" "image"
                                      "source" (list "type" "base64"
                                                     "media_type" (getf version :media-type)
                                                     "data" (cosmokit:binary-to-base64
                                                             (getf version :data)))))
                            parts)))
                   (t (%unsupported (format nil "user/tool-result content ~(~a~)"
                                            (eikonal.harness.native.llm:content-block-type block))))))
    (coerce (nreverse parts) 'vector)))

(defun %message-blocks (message images access file-ids model on-replay-degrade)
  "The wire blocks one non-system MESSAGE contributes."
  (cond
    ((eq (eikonal.harness.native.llm:message-role message) :assistant)
     (%assistant-blocks message model on-replay-degrade))
    ((and (eq (eikonal.harness.native.llm:message-role message) :tool)
          (eikonal.harness.native.llm:message-tool-call-id message))
     ;; A native V4 tool message states the call on the message itself and
     ;; carries the result blocks directly; the wrapper form below is the
     ;; released V3 shape.
     (list (list* "type" "tool_result"
                  "tool_use_id" (eikonal.harness.native.llm:message-tool-call-id message)
                  "content" (%input-parts (eikonal.harness.native.llm:message-content message)
                                          images access file-ids)
                  (when (eikonal.harness.native.llm:message-is-error message)
                    (list "is_error" t)))))
    (t
     (loop for block across (eikonal.harness.native.llm:message-content message)
           ;; A tool result contributes one block, which is why it is wrapped:
           ;; an APPEND of a bare plist would splice its entries into the block
           ;; list and lose the block boundary.
           append (if (eq (eikonal.harness.native.llm:content-block-type block) :tool-result)
                      (list (list* "type" "tool_result"
                                   "tool_use_id"
                                   (eikonal.harness.native.llm:content-block-tool-call-id block)
                                   "content" (%input-parts
                                              (eikonal.harness.native.llm:content-block-content block)
                                              images access file-ids)
                                   (when (eikonal.harness.native.llm:content-block-error-p block)
                                     (list "is_error" t))))
                      (coerce (%input-parts (vector block) images access file-ids) 'list))))))

(defun %join-system (parts)
  "PARTS joined with a blank line between them, empty ones dropped."
  (let ((kept (remove-if (lambda (part) (or (null part) (zerop (length part)))) parts)))
    (with-output-to-string (out)
      (loop for part in kept
            for first = t then nil
            do (unless first (format out "~c~c" #\Newline #\Newline))
               (write-string part out)))))

(defparameter +interrupted-tool-result-text+
  (concatenate
   'string
   "The tool call was interrupted before its result was recorded. Its outcome is"
   " unknown. Decide whether to retry from the tool semantics: retry only if the"
   " operation is read-only or idempotent; if it may have side effects, first"
   " verify external state or ask the user. Do not retry blindly.")
  "What the model is told about a call nothing recorded an outcome for.")

(defun %synthetic-tool-result (call-id)
  "The wire tool_result that closes an unanswered CALL-ID."
  (list "type" "tool_result"
        "tool_use_id" call-id
        "content" (vector (list "type" "text" "text" +interrupted-tool-result-text+))
        "is_error" t))

(defun %check-tool-pairing (messages)
  "Pair every assistant tool call with a result, closing the ones nothing answered.

The provider requires each call to be answered by the user turn that follows it
and refuses a result without a call outright.  A run that died while a tool body
was executing can leave a call unanswered — the durable log keeps the assistant
message and the `tool/call' row, and the turn can even be closed by the image's
termination unwind — and that gap sits in the middle of the history, where it
cannot be appended away.  Refusing the whole request would make every later turn
fail, so the missing answers are synthesized here as error results; the text
says the outcome is unknown, which is what keeps the model from blindly
repeating a side-effecting call.

A user turn's real results are moved ahead of its other blocks, which is the
order the protocol reads them in.  Answers the message list, extended by a final
user turn when the history itself ends with an unanswered call."
  (let ((pending '()))
    (dolist (message messages)
      (let ((content (%wire-field message "content")))
        (cond ((equal (%wire-field message "role") "assistant")
               (let ((calls (remove-if-not (lambda (block)
                                             (equal (%wire-field block "type") "tool_use"))
                                           content)))
                 (when (/= (length (remove-duplicates calls :key (lambda (b) (%wire-field b "id"))
                                                        :test #'equal))
                           (length calls))
                   (error (eikonal.harness.native.llm:make-llm-error
                           "DeepSeek Messages duplicate tool call id" "INVALID_REQUEST")))
                 (setf pending (mapcar (lambda (block) (%wire-field block "id")) calls))))
              ((equal (%wire-field message "role") "user")
               (let ((results (remove-if-not (lambda (block)
                                               (equal (%wire-field block "type") "tool_result"))
                                             content)))
                 (dolist (result results)
                   (let ((id (%wire-field result "tool_use_id")))
                     (unless (member id pending :test #'equal)
                       (error (eikonal.harness.native.llm:make-llm-error
                               "DeepSeek Messages tool result has no matching call"
                               "INVALID_REQUEST")))
                     (setf pending (remove id pending :test #'equal :count 1))))
                 ;; The calls this turn did not answer were interrupted; close
                 ;; them in declaration order, ahead of the turn's other blocks.
                 (let ((synthetic (loop for id in pending
                                        collect (%synthetic-tool-result id))))
                   (setf pending '())
                   (let ((kept (remove-if (lambda (block)
                                            (equal (%wire-field block "type") "tool_result"))
                                          content)))
                     (setf message (%set-wire-field message "content"
                                                    (append results synthetic kept))))))))))
    (if (null pending)
        messages
        (append messages
                (list (list "role" "user"
                            "content" (loop for id in pending
                                            collect (%synthetic-tool-result id))))))))

(defun messages-serialize (options connection history images access
                           &optional on-replay-degrade file-ids)
  "Serialize one complete request using already prepared image bytes.

OPTIONS is the provider-neutral request, CONNECTION the validated defaults and
thinking policy, HISTORY the image-projected history with complete system
snapshots, IMAGES the request versions for retained images, and ACCESS the
execution-world path resolver.  FILE-IDS, when given, selects file references
instead of inline bytes, and every retained image must have one."
  (let* ((model (find (getf options :model) (connection-models connection)
                      :key #'catalog-model-id :test #'equal))
         (defaults (connection-defaults connection))
         (in-history (and model
                          (eq (catalog-model-system-prompt-update model) :in-history)))
         (head '())
         (tail '())
         (last-message nil)
         (history-system nil)
         (system-updates '()))
    (labels ((add (message)
               (let ((cell (list message)))
                 (if tail (setf (cdr tail) cell) (setf head cell))
                 (setf tail cell)
                 (setf last-message message)))
             (flush-system-updates ()
               (when system-updates
                 (unless (and last-message
                              (equal (%wire-field last-message "role") "user"))
                   (%unsupported "system update without a preceding user or tool-result turn"))
                 (dolist (update (nreverse system-updates))
                   (add update))
                 (setf system-updates '()))))
      (loop for wire-message across history
            for message = (eikonal.harness.native.llm:decode-message wire-message)
            do (if (eq (eikonal.harness.native.llm:message-role message) :system)
                   (let* ((content (eikonal.harness.native.llm:message-content message))
                          (texts (remove-if-not (lambda (block)
                                                  (eq (eikonal.harness.native.llm:content-block-type block)
                                                      :text))
                                                content)))
                     (unless (= (length texts) (length content))
                       (%unsupported "non-text system message"))
                     (let ((text (with-output-to-string (out)
                                   (loop for block across content
                                         do (write-string
                                             (eikonal.harness.native.llm:content-block-text block) out)))))
                       (if (and in-history head)
                           (progn
                             (when (zerop (length text))
                               (%unsupported "empty in-history system update"))
                             (push (list "role" "system"
                                         "content" (list (list "type" "text" "text" text)))
                                   system-updates))
                           (setf history-system text))))
                   (progn
                     (when (eq (eikonal.harness.native.llm:message-role message) :assistant)
                       (flush-system-updates))
                     (let ((content (%message-blocks message images access file-ids
                                                     (getf options :model)
                                                     on-replay-degrade))
                           ;; A native V4 tool message is a user turn on this
                           ;; wire: its blocks are tool_result blocks, which the
                           ;; protocol carries in a user message.
                           (role (if (eq (eikonal.harness.native.llm:message-role message) :tool)
                                     "user"
                                     (string-downcase
                                      (symbol-name (eikonal.harness.native.llm:message-role message))))))
                       (if (and last-message (equal (%wire-field last-message "role") role))
                           (setf last-message
                                 (%set-wire-field last-message "content"
                                                  (nconc (%wire-field last-message "content")
                                                         content)))
                           (add (list "role" role "content" content)))))))
      (flush-system-updates))
    (let ((messages (%check-tool-pairing head)))
      (dolist (message messages)
        (setf message (%set-wire-field message "content"
                                       (coerce (%wire-field message "content") 'vector))))
      (let* ((effort (if (purpose-named-p options "session-title")
                         "off"
                         (or (getf options :reasoning-effort)
                             (request-defaults-reasoning-effort defaults)
                             (if (eq (request-defaults-thinking defaults) :disabled)
                                 "off"
                                 "high"))))
             (system (%join-system (list (getf options :system) history-system)))
             (temperature (getf options :temperature))
             (stop (getf options :stop))
             (tools (getf options :tools)))
        (unless (and (find effort +reasoning-efforts+ :test #'equal)
                     (not (and (eq (request-defaults-thinking defaults) :disabled)
                               (not (equal effort "off")))))
          (error (eikonal.harness.native.llm:make-llm-error
                  (format nil "DeepSeek Messages does not support reasoning effort ~a" effort)
                  "UNSUPPORTED_REASONING_EFFORT")))
        (append (list "model" (getf options :model)
                      "stream" t
                      "messages" (coerce messages 'vector)
                      "max_tokens" (or (getf options :max-tokens)
                                       (and model (catalog-model-max-tokens model))
                                       (connection-max-tokens connection))
                      "thinking" (list "type" (if (equal effort "off") "disabled" "enabled")))
                (unless (equal effort "off")
                  (list "output_config" (list "effort" effort)))
                (when (plusp (length system))
                  (list "system" system))
                (when temperature (list "temperature" temperature))
                (when stop (list "stop_sequences" stop))
                (when tools
                  (list "tools"
                        (map 'vector (lambda (tool)
                                       (list "name" (getf tool :name)
                                             "description" (getf tool :description)
                                             "input_schema" (getf tool :parameters)))
                             tools))))))))
