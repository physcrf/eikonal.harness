;;;; chat-serialize.lisp --- harness messages into DeepSeek chat completions
;;;;
;;;; Port of `protocols/chat-completions/serialize.ts`.  Text-only requests keep
;;;; the compact string user content; the image path resolves durable attachments
;;;; into ordered file-id or inline parts, and tool-result images follow their
;;;; string-only tool messages in a separate user message.
;;;;
;;;; The wire request this file builds, as a plist of string keys:
;;;;
;;;;   ("model" "…" "messages" #(MESSAGE…) "stream" t
;;;;    "stream_options" ("include_usage" t)
;;;;    ["thinking" ("type" "enabled" | "disabled")]
;;;;    ["reasoning_effort" "low" | "high" | "max"] ["tools" #(TOOL…)]
;;;;    ["temperature" 0.5] ["max_tokens" 100] ["stop" #("…")])
;;;;   message  ("role" "system" | "user" | "assistant" | "tool" …)
;;;;   tool     ("type" "function" "function" ("name" "…" "description" "…"
;;;;              "parameters" OBJECT))
;;;;   part     ("type" "text" "text" "…")
;;;;            ("type" "file" "file_id" "…")
;;;;            ("type" "image_url" "image_url" ("url" "data:…;base64,…"))
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The request options are the harness plist
;;;;     `GenerateOptions` is `(:provider :model :messages :system :tools
;;;;     :temperature :max-tokens :stop :reasoning-effort :session-id :purpose
;;;;     :signal)`; the tool shape is `(:name "…" :description "…" :parameters
;;;;     OBJECT)`, which no ported package declares because only an adapter reads
;;;;     it.
;;;;
;;;;   Request images are a table keyed by attachment id
;;;;     `images.requestImages` is a `ReadonlyMap` upstream and an EQUAL hash
;;;;     table here, because an attachment id is a string.
;;;;
;;;;   The image representation is a plist
;;;;     `{kind: 'file', resolveFileId}` is `(:kind :file :resolve-file-id FN)`
;;;;     and `{kind: 'base64'}` is `(:kind :base64)`.  The resolver is
;;;;     synchronous, which is why the whole file is: an upload either finished
;;;;     or it signalled.
;;;;
;;;;   An empty object is EIKONAL.HARNESS.UTIL.JSON's own value
;;;;     `stream_options` and a tool's `parameters` are objects, and an empty one
;;;;     is not NIL in this port; see that package's header.

(in-package #:eikonal.harness.native.llm-deepseek)

(alexandria:define-constant +tool-result-image-text+ "Attached image(s) from tool result:"
  :test #'equalp
  :documentation "The lead-in text of the user message that carries tool-result images.")

;;; ---------------------------------------------------------------------------
;;; Thinking
;;; ---------------------------------------------------------------------------

(defun %reasoning-effort (effort)
  "Validate one adapter-owned effort before resolving its wire fields.

The four levels are the provider's own; anything else is refused rather than
clamped, because a caller that asked for an effort this route cannot express
should hear about it."
  (if (and (stringp effort) (find effort +reasoning-efforts+ :test #'equal))
      effort
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek does not support reasoning effort ~s" effort)
              "UNSUPPORTED_REASONING_EFFORT"))))

(defun %resolve-thinking (options defaults)
  "Resolve one legal thinking and effort pair.

`off` never reaches the wire as an effort: it means thinking is disabled, which
is a different field.  The result carries :THINKING and, when the effort is one
of the three enabled levels, :REASONING-EFFORT."
  (when (purpose-named-p options "session-title")
    (return-from %resolve-thinking (list :thinking "disabled")))
  (let* ((requested (getf options :reasoning-effort))
         (effort (if (null requested)
                     (request-defaults-reasoning-effort defaults)
                     (%reasoning-effort requested)))
         (thinking (request-defaults-thinking defaults)))
    (when (and (eq thinking :disabled) effort (not (equal effort "off")))
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek deployment does not support reasoning effort ~s" effort)
              "UNSUPPORTED_REASONING_EFFORT")))
    (cond ((equal effort "off") (list :thinking "disabled"))
          ((member effort '("low" "high" "max") :test #'equal)
           (list :thinking "enabled" :reasoning-effort effort))
          ((null thinking) '())
          (t (list :thinking (if (eq thinking :enabled) "enabled" "disabled"))))))

;;; ---------------------------------------------------------------------------
;;; Text
;;; ---------------------------------------------------------------------------

(defun %flatten-text (blocks)
  "The text blocks of BLOCKS joined, which is what a user or tool message carries."
  (with-output-to-string (out)
    (loop for block across blocks
          when (eq (eikonal.harness.native.llm:content-block-type block) :text)
            do (write-string (eikonal.harness.native.llm:content-block-text block) out))))

(defun %assert-text-only (blocks)
  "Reject image content before any text-flattening path can silently erase it."
  (when (eikonal.harness.native.llm:content-has-image blocks)
    (error (eikonal.harness.native.llm:make-llm-error
            "The DeepSeek chat-completions adapter does not support image content."
            "UNSUPPORTED_CONTENT"))))

(defun %assert-supported-image-roles (messages)
  "Reject roles whose DeepSeek history format cannot carry image input."
  (loop for message across messages
        do (when (and (not (member (eikonal.harness.native.llm:message-role message)
                                   '(:user :tool) :test #'eq))
                      (eikonal.harness.native.llm:content-has-image (eikonal.harness.native.llm:message-content message)))
             (error (eikonal.harness.native.llm:make-llm-error
                     (format nil "The DeepSeek chat-completions adapter cannot represent image content in a ~(~a~) message."
                             (eikonal.harness.native.llm:message-role message))
                     "UNSUPPORTED_CONTENT")))))

;;; ---------------------------------------------------------------------------
;;; Images
;;; ---------------------------------------------------------------------------

(defun image-serialization-options (representation request-images
                                    &key resolve-image-access max-request-image-bytes
                                      max-images-per-request byte-quantum count-quantum)
  "The dependencies a request needs only when it carries image input.

REPRESENTATION is one representation used for every retained image in this
request, REQUEST-IMAGES the request versions prepared for the conservatively
retained normalized attachments keyed by attachment id, and
MAX-REQUEST-IMAGE-BYTES the positive bound on accumulated represented bytes."
  (list :representation representation
        :request-images request-images
        :resolve-image-access resolve-image-access
        :max-request-image-bytes max-request-image-bytes
        :max-images-per-request max-images-per-request
        :byte-quantum byte-quantum
        :count-quantum count-quantum))

(defun %request-image-version (images attachment-id)
  "The prepared request version IMAGES holds for ATTACHMENT-ID, or a refusal."
  (let ((version (gethash attachment-id (getf images :request-images))))
    (unless version
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek request image ~a was not prepared." attachment-id)
              "INVALID_REQUEST")))
    version))

(defun %image-handle (ref version resolve-access preceded-by-content-p)
  "The text part that describes one exact request preview to the model."
  (list "type" "text"
        "text" (concatenate 'string
                            (if preceded-by-content-p (string #\Newline) "")
                            (eikonal.harness.native.llm:request-image-handle-text
                             ref version
                             (and resolve-access (funcall resolve-access ref))))))

(defun %image-parts (block images location preceded-by-content-p)
  "Return two values: one image's descriptor text part and its wire image part."
  (let* ((ref (eikonal.harness.native.llm:content-block-attachment block))
         (version (%request-image-version images (eikonal.harness.native.llm:attachment-ref-attachment-id ref)))
         (representation (getf images :representation))
         (image (if (eq (getf representation :kind) :file)
                    (list "type" "file"
                          "file_id" (funcall (getf representation :resolve-file-id)
                                             version block location))
                    (list "type" "image_url"
                          "image_url"
                          (list "url" (format nil "data:~a;base64,~a"
                                              (getf version :media-type)
                                              (cosmokit:binary-to-base64 (getf version :data))))))))
    (values (%image-handle ref version (getf images :resolve-image-access)
                           preceded-by-content-p)
            image)))

(defun %content-parts (blocks images message next-image)
  "Convert user or nested tool-result BLOCKS into ordered wire parts.

NEXT-IMAGE is a cons whose car counts occurrences within one message, so a nested
tool-result image and a top-level one are numbered in the order the provider
reads them."
  (let ((parts '()))
    (loop for block across blocks
          do (cond ((eq (eikonal.harness.native.llm:content-block-type block) :text)
                    (let ((text (eikonal.harness.native.llm:content-block-text block)))
                      (when (plusp (length text))
                        (push (list "type" "text" "text" text) parts))))
                   ((eq (eikonal.harness.native.llm:content-block-type block) :image)
                    (incf (car next-image))
                    (multiple-value-bind (handle image)
                        (%image-parts block images
                                      (list :message message :image (car next-image))
                                      (plusp (length parts)))
                      ;; PARTS is built in reverse, so the image is pushed before
                      ;; the handle that must precede it.
                      (push handle parts)
                      (push image parts)))
                   ((eq (eikonal.harness.native.llm:content-block-type block) :tool-result)
                    ;; CONTENT-PARTS is already in forward order, and PARTS is
                    ;; built in reverse, so the nested parts are pushed in
                    ;; forward order rather than reversed again.
                    (dolist (nested (%content-parts (eikonal.harness.native.llm:content-block-content block)
                                                    images message next-image))
                      (push nested parts)))))
    (nreverse parts)))

(defun %user-content (parts)
  "Keep text-only user messages on the compact string wire form."
  (if (every (lambda (part) (equal (getf part "type") "text")) parts)
      (with-output-to-string (out)
        (loop for part in parts do (write-string (getf part "text") out)))
      (coerce parts 'vector)))

;;; ---------------------------------------------------------------------------
;;; Assistant history
;;; ---------------------------------------------------------------------------

(defun %serialize-assistant (message)
  "Serialize one assistant message: text, reasoning, and tool calls.

Text-less turns send `\"\"` and never null.  The official samples replay
`message.content` verbatim, and some gateways reject null outright; a
reasoning-only turn is worse, because the message sits durably in the session log
and a null there would brick every later turn of that session."
  (let ((text (%flatten-text (eikonal.harness.native.llm:message-content message)))
        (reasoning (with-output-to-string (out)
                     (loop for block across (eikonal.harness.native.llm:message-content message)
                           when (eq (eikonal.harness.native.llm:content-block-type block) :reasoning)
                             do (write-string (eikonal.harness.native.llm:content-block-text block) out))))
        (calls '()))
    (loop for block across (eikonal.harness.native.llm:message-content message)
          when (eq (eikonal.harness.native.llm:content-block-type block) :tool-call)
            do (push (list "id" (eikonal.harness.native.llm:content-block-id block)
                           "type" "function"
                           "function" (list "name" (eikonal.harness.native.llm:content-block-name block)
                                            "arguments" (eikonal.harness.native.llm:content-block-arguments block)))
                     calls))
    (setf calls (nreverse calls))
    (append (list "role" "assistant" "content" text)
            ;; CoT passback on every reasoning-carrying turn.  The official rule
            ;; requires it on tool-call turns and ignores it elsewhere; a gateway
            ;; re-encoding the conversation for another vendor recovers that
            ;; turn's upstream thinking signature by hashing this exact text,
            ;; which a tool-call-free turn carries nowhere else.
            (when (plusp (length reasoning))
              (list "reasoning_content" reasoning))
            (when calls
              (list "tool_calls" (coerce calls 'vector))))))

;;; ---------------------------------------------------------------------------
;;; The conversation
;;; ---------------------------------------------------------------------------

(defun serialize-messages (messages)
  "Serialize the conversation without images.

A `tool-result` block becomes a standalone `\"tool\"` message; the harness puts
each tool result in its own user-role message, so a mixed user message
contributes its text first and its tool results as separate wire messages after.
Order is preserved, each tool result expanded into its own entry."
  (let ((wire '()))
    (loop for wire-message across messages
          for message = (eikonal.harness.native.llm:decode-message wire-message)
          do (%assert-text-only (eikonal.harness.native.llm:message-content message))
             (cond ((eq (eikonal.harness.native.llm:message-role message) :system)
                    (push (list "role" "system"
                                "content" (%flatten-text (eikonal.harness.native.llm:message-content message)))
                          wire))
                   ((eq (eikonal.harness.native.llm:message-role message) :assistant)
                    (push (%serialize-assistant message) wire))
                   (t (let* ((content (eikonal.harness.native.llm:message-content message))
                             (results (remove-if-not (lambda (block)
                                                       (eq (eikonal.harness.native.llm:content-block-type block)
                                                           :tool-result))
                                                     content))
                             (text (%flatten-text content)))
                        (when (or (plusp (length text)) (null results))
                          (push (list "role" "user" "content" text) wire))
                        (loop for result across results
                              ;; Empty tool output still needs SOME content on the wire.
                              do (let ((result-text
                                        (%flatten-text (eikonal.harness.native.llm:content-block-content result))))
                                   (push (list "role" "tool"
                                               "tool_call_id"
                                               (eikonal.harness.native.llm:content-block-tool-call-id result)
                                               "content" (if (plusp (length result-text))
                                                             result-text
                                                             "(no output)"))
                                         wire)))))))
    (coerce (nreverse wire) 'vector)))

(defun serialize-messages-with-images (messages images)
  "Serialize image-capable history after resolving durable attachments.

Consecutive tool results keep string `\"tool\"` messages and share one following
user message containing their images.  MESSAGES is request history whose
offloaded occurrences are already placeholder text."
  (%assert-supported-image-roles messages)
  (let ((wire '())
        (pending '()))
    (labels ((flush ()
               (when pending
                 (push (list "role" "user"
                             "content" (coerce (list* (list "type" "text"
                                                            "text" +tool-result-image-text+)
                                                      (nreverse pending))
                                               'vector))
                       wire)
                 (setf pending '()))))
      (loop for wire-message across messages
            for message = (eikonal.harness.native.llm:decode-message wire-message)
            for index from 1
            do (let ((next-image (cons 0 nil)))
                 (cond ((eq (eikonal.harness.native.llm:message-role message) :system)
                        (flush)
                        (push (list "role" "system"
                                    "content" (%flatten-text (eikonal.harness.native.llm:message-content message)))
                              wire))
                       ((eq (eikonal.harness.native.llm:message-role message) :assistant)
                        (flush)
                        (push (%serialize-assistant message) wire))
                       (t (let* ((content (eikonal.harness.native.llm:message-content message))
                                 (regular (remove-if (lambda (block)
                                                       (eq (eikonal.harness.native.llm:content-block-type block)
                                                           :tool-result))
                                                     content))
                                 (results (remove-if-not (lambda (block)
                                                           (eq (eikonal.harness.native.llm:content-block-type block)
                                                               :tool-result))
                                                         content))
                                 (parts (%user-content (%content-parts regular images index next-image))))
                            (when (or (plusp (length parts)) (null results))
                              (flush)
                              (push (list "role" "user" "content" parts) wire))
                            (loop for result across results
                              do (let* ((result-parts (%content-parts
                                                    (eikonal.harness.native.llm:content-block-content result)
                                                    images index next-image))
                                     (text (with-output-to-string (out)
                                             (loop for part in result-parts
                                                   when (equal (getf part "type") "text")
                                                     do (write-string (getf part "text") out)))))
                                (push (list "role" "tool"
                                            "tool_call_id" (eikonal.harness.native.llm:content-block-tool-call-id result)
                                            "content" (if (plusp (length text)) text "(no output)"))
                                      wire)
                                (dolist (part result-parts)
                                  (unless (equal (getf part "type") "text")
                                    (push part pending))))))))))
      (flush)
      (coerce (nreverse wire) 'vector))))

;;; ---------------------------------------------------------------------------
;;; The request
;;; ---------------------------------------------------------------------------

(defun %wire-tools (options)
  "The request's tool declarations, or NIL when it states none."
  (let ((tools (getf options :tools)))
    (when (and tools (plusp (length tools)))
      (map 'vector (lambda (tool)
                     (list "type" "function"
                           "function" (list "name" (getf tool :name)
                                            "description" (getf tool :description)
                                            "parameters" (getf tool :parameters))))
           tools))))

(defun %request-with-messages (options messages defaults)
  "Assemble the request fields shared by the text-only and image-capable paths."
  (let* ((tools (%wire-tools options))
         (thinking (%resolve-thinking options defaults))
         (temperature (getf options :temperature))
         (max-tokens (getf options :max-tokens))
         (stop (getf options :stop)))
    (append (list "model" (getf options :model)
                  "messages" messages
                  "stream" t
                  "stream_options" (list "include_usage" t))
            (when (getf thinking :thinking)
              (list "thinking" (list "type" (getf thinking :thinking))))
            (when (getf thinking :reasoning-effort)
              (list "reasoning_effort" (getf thinking :reasoning-effort)))
            (when tools (list "tools" tools))
            (when temperature (list "temperature" temperature))
            (when max-tokens (list "max_tokens" max-tokens))
            (when stop (list "stop" stop)))))

(defun serialize-request (options &optional defaults)
  "Build the full wire request for a text-only call.

The request always streams with usage reporting on, and optional fields are
omitted rather than sent as null so provider defaults apply."
  (let ((messages '()))
    (when (getf options :system)
      (push (list "role" "system" "content" (getf options :system)) messages))
    (setf messages (append (nreverse messages)
                           (coerce (serialize-messages (getf options :messages)) 'list)))
    (%request-with-messages options (coerce messages 'vector) defaults)))

(defun %assert-retained-images-fit (messages images)
  "Reject a request whose retained occurrences still exceed the route budget.

The failure names how many more oldest retained occurrences need durable omission
before the request can be retried."
  (let* ((representation (if (eq (getf (getf images :representation) :kind) :file)
                             "raw"
                             "base64"))
         (offload-images
           (eikonal.harness.native.llm:required-image-offload
            messages
            (list :representation (if (equal representation "raw") :raw :base64)
                  :max-bytes (getf images :max-request-image-bytes)
                  :max-images (getf images :max-images-per-request)
                  :byte-quantum (getf images :byte-quantum)
                  :count-quantum (getf images :count-quantum))
            (lambda (block)
              (getf (%request-image-version
                     images
                     (eikonal.harness.native.llm:attachment-ref-attachment-id
                      (eikonal.harness.native.llm:content-block-attachment block)))
                    :bytes)))))
    (when (plusp offload-images)
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek ~a request images exceed the route budget; ~a more oldest occurrence(s) must be offloaded."
                      representation offload-images)
              eikonal.harness.native.llm:+image-offload-required-code+
              :offload-images offload-images)))))

(defun serialize-request-with-images (options images &optional defaults)
  "Build one image-capable request while keeping durable bytes out of session messages.

Offloaded occurrences become per-image text, and retained occurrences must fit
the route budget at their exact request-version byte lengths."
  (%assert-supported-image-roles (getf options :messages))
  (%assert-retained-images-fit (getf options :messages) images)
  (let* ((resolve-access (getf images :resolve-image-access))
         (request-messages (eikonal.harness.native.llm:project-offloaded-images
                            (getf options :messages)
                            (lambda (ref)
                              (eikonal.harness.native.llm:offloaded-image-text
                               ref (and resolve-access (funcall resolve-access ref))))))
         (messages '()))
    (when (getf options :system)
      (push (list "role" "system" "content" (getf options :system)) messages))
    (setf messages (append (nreverse messages)
                           (coerce (serialize-messages-with-images request-messages images)
                                   'list)))
    (%request-with-messages options (coerce messages 'vector) defaults)))
