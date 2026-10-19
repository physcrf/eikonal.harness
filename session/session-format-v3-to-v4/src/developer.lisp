;;;; developer.lisp --- native V4 developer messages and deferred tool schemas
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/developer.ts.
;;;;
;;;; V4 adds a `developer' role: a durable message that announces tool additions
;;;; and removals to the model.  The two tool-change block types are legal only
;;;; there, a tool addition names the tool and never inlines its definition, and
;;;; the header reference is required exactly when additions are present.  The same
;;;; check also refuses the V4-only `deferLoading' marker on a V3-era request tool
;;;; unless it is the boolean true.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Tags and members are keywords
;;;;     `tool-addition' is :TOOL-ADDITION, `toolName' is :TOOL-NAME and
;;;;     `headerSeq' is :HEADER-SEQ; a decoded row's tags are keywords, and the
;;;;     wire spelling appears only in diagnostics through %TYPE-TEXT.
;;;;   `Object.hasOwn' is a plist walk
;;;;     A present `headerSeq' or `tool' member is different from an absent one,
;;;;     which is %MEMBER-PRESENT-P.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %developer-refuse (message)
  "Refuse with MESSAGE, the original's bare `SessionFormatError'."
  (error 'session-format-error :message message))

(defun %assert-tool-change (block developer-p)
  "Refuse a tool-change BLOCK outside a developer message.

A block that is not a tool-change (or not an object) passes."
  (when (and (is-session-format-json-object block)
             (member (%type-tag (%field block :type) "tool-change block")
                     '(:tool-addition :tool-removal) :test #'eq))
    (let ((tag (%type-tag (%field block :type) "tool-change block")))
      (unless developer-p
        (%developer-refuse (format nil "format v4 ~a requires developer role"
                                   (%text tag))))
      (let ((tool-name (%field block :tool-name)))
        (unless (and (stringp tool-name) (plusp (length tool-name)))
          (%developer-refuse (format nil "format v4 ~a requires a nonempty toolName"
                                     (%text tag)))))
      (when (and (eq tag :tool-addition)
                 (%member-present-p block :tool))
        (%developer-refuse "format v4 tool-addition must omit inline tool definitions")))))

(defun %assert-developer-content (content developer-p)
  "Check every tool-change block of CONTENT with DEVELOPER-P in force."
  (when (%array-p content)
    (loop for block across content
          do (%assert-tool-change block developer-p))))

(defun %assert-developer-message (message)
  "Validate MESSAGE as a native developer message."
  (%assert-developer-content (%field message :content) t)
  (let ((id (%field message :id))
        (source (%field message :source)))
    (unless (and (stringp id) (plusp (length id))
                 (%array-p (%field message :content))
                 (is-session-format-json-object source)
                 (let ((kind (%field source :kind)))
                   (and kind
                        (not (eq kind :plugin))
                        (not (equal kind "plugin")))))
      (%developer-refuse
       "format v4 developer message requires id, role, content, and a producer-owned source"))))

(defun %assert-ordinary-message (value)
  "Check one ordinary message position, refusing a developer role there."
  (when (is-session-format-json-object value)
    (when (eq (%field value :role) :developer)
      (%developer-refuse
       "format v4 developer/message and developer role must occur together"))
    (%assert-developer-content (%field value :content) nil)))

(defun %developer-positive (value subject)
  "Refuse VALUE unless it is a positive count, naming SUBJECT."
  (when (zerop (session-format-count value subject))
    (%developer-refuse (format nil "~a must be positive" subject)))
  value)

(defun %assert-developer-event (data)
  "Validate one `developer/message' event's data."
  (let ((message (%field data :message)))
    (unless (and (is-session-format-json-object message)
                 (eq (%field message :role) :developer))
      (%developer-refuse
       "format v4 developer/message requires turn, step, and a developer message"))
    (dolist (field '(:turn :step))
      (%developer-positive (%field data field)
                           (format nil "developer/message ~a" (%text field))))
    (%assert-developer-message message)
    (let* ((content (%field message :content))
           (additions
             (and (%array-p content)
                  (loop for block across content
                        thereis (and (is-session-format-json-object block)
                                     (eq (%type-tag (%field block :type)
                                                    "developer content block")
                                         :tool-addition))))))
      (if additions
          (session-format-count (%field data :header-seq)
                                "developer/message headerSeq")
          (when (%member-present-p data :header-seq)
            (%developer-refuse
             "format v4 developer/message must omit headerSeq without tool additions"))))))

(defun %assert-ordinary-event (type data)
  "Check TYPE's ordinary message positions in DATA."
  (case type
    (:user/message (%assert-ordinary-message data))
    ((:system/message :assistant/message :tool/result)
     (%assert-ordinary-message (%field data :message)))
    ((:agent/inbox/spliced :session/title-llm-request)
     (let ((messages (%field data (if (eq type :agent/inbox/spliced)
                                      :inserted :messages))))
       (when (%array-p messages)
         (loop for message across messages
               do (%assert-ordinary-message message)))))
    (t nil)))

(defun %assert-developer-stream (stream)
  "Check STREAM's chunk entries for tool-change blocks outside a developer message."
  (when (%array-p stream)
    (loop for entry across stream
          when (and (is-session-format-json-object entry)
                    (eq (%field entry :type) :chunk))
            do (let ((chunk (%field entry :chunk)))
                 (when (is-session-format-json-object chunk)
                   (case (%type-tag (%field chunk :type) "chunk type")
                     (:block-end
                      (%assert-tool-change (%field chunk :block) nil))
                     (:block-start
                      (when (member (%type-tag (%field chunk :block-type)
                                               "chunk block type")
                                    '(:tool-addition :tool-removal) :test #'eq)
                        (%developer-refuse
                         "format v4 tool-change blocks require developer role")))
                     (t nil)))))))

(defun %assert-request-tools (data)
  "Refuse a request tool whose `deferLoading' is present and not true."
  (let* ((header (%field data :header))
         (tools (and (is-session-format-json-object header) (%field header :tools))))
    (when (%array-p tools)
      (loop for tool across tools
            when (and (is-session-format-json-object tool)
                      (%member-present-p tool :defer-loading))
              do (unless (eq (%field tool :defer-loading) t)
                   (%developer-refuse
                    "format v4 tool deferLoading must be true when present"))))))

(defun assert-v4-developer-data (event)
  "Validate EVENT's native V4 developer message, tool-change blocks, and deferred
tool schemas.

Malformed legacy message slots remain available to recoverable decoding; only a
recognized V4-only value is refused here."
  (unless (is-session-format-json-object event)
    ;; A decoded row that is not an object has no message slot to inspect; the
    ;; scanner's structural checks own that refusal.
    (return-from assert-v4-developer-data nil))
  (let ((type (%field event :type))
        (data (%field event :data)))
    (if (not (is-session-format-json-object data))
        (when (eq type :developer/message)
          (%developer-refuse "format v4 developer/message data must be an object"))
        (progn
          (if (eq type :developer/message)
              (%assert-developer-event data)
              (%assert-ordinary-event type data))
          (when (eq type :compaction/summary)
            (%assert-developer-content (%field data :summary) nil)
            (%assert-developer-content (%field data :raw-output) nil))
          (when (member type '(:assistant/message :assistant/attempt) :test #'eq)
            (%assert-developer-stream (%field data :stream)))
          (when (eq type :request/header)
            (%assert-request-tools data))))
    nil))
