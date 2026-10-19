;;;; retired-syntax.lisp --- retired native syntax is a hard refusal
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/retired-syntax.ts.
;;;;
;;;; Some released syntax has no V4 reading at all: the code-dispatch event types,
;;;; a request header's `system' member, and `tool-result' wrapper blocks inside
;;;; interpreted content.  They are refused even when an earlier row-level failure
;;;; made the row recoverable, so a repair step cannot silently keep them.
;;;; Tool arguments, replay state, schema parameters, and nested extension values
;;;; stay opaque.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `Object.hasOwn' is a plist walk
;;;;     `header.system' presence is %MEMBER-PRESENT-P, because a member that is
;;;;     present and false is different from one that is absent.
;;;;   Block types are keywords
;;;;     `block.type === "tool-result"' is (:TYPE :TOOL-RESULT).

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %retired-block-p (block)
  "Whether BLOCK is a retired `tool-result' wrapper."
  (and (is-session-format-json-object block)
       (eq (%type-tag (%field block :type) "block type") :tool-result)))

(defun %retired-content (content subject)
  "Refuse CONTENT when it carries a retired wrapper block."
  (when (%array-p content)
    (loop for block across content
          when (%retired-block-p block)
            do (error 'session-format-error
                      :message (format nil
                                       "~a must not contain a released tool-result wrapper"
                                       subject))))
  content)

(defun %retired-message-content (message subject)
  "Refuse MESSAGE's content when it carries a retired wrapper block."
  (when (is-session-format-json-object message)
    (%retired-content (%field message :content) subject)))

(defun %retired-refuse (subject)
  "Refuse the wrapper block SUBJECT names."
  (error 'session-format-error
         :message (format nil "~a must not contain a released tool-result wrapper"
                          subject)))

(defun %retired-stream (stream subject)
  "Refuse a retired wrapper in STREAM's `chunk' entries."
  (when (%array-p stream)
    (loop for entry across stream
          when (and (is-session-format-json-object entry)
                    (eq (%field entry :type) :chunk))
            do (let ((chunk (%field entry :chunk)))
                 (when (is-session-format-json-object chunk)
                   (case (%type-tag (%field chunk :type) "chunk type")
                     (:block-end
                      (when (%retired-block-p (%field chunk :block))
                        (%retired-refuse subject)))
                     (:block-start
                      (when (eq (%type-tag (%field chunk :block-type)
                                           "chunk block type")
                                :tool-result)
                        (%retired-refuse subject)))
                     (t nil)))))))

(defun assert-v4-retired-syntax (row)
  "Refuse ROW's retired headers, PTC tags, and tool-result blocks.

ROW may be a parsed physical row or a complete native logical event; the members
read are the same.  Non-object rows pass, and an object of an unrelated type is
inspected only for the two `assistant' stream shapes."
  (when (is-session-format-json-object row)
    (let ((type (%field row :type))
          (data (%field row :data)))
      (when (and (member type '(:tool/code-dispatch-start :tool/code-dispatch)
                         :test #'eq)
                 (not (eq (%field row :ignorable) t)))
        (error 'session-format-unsupported-migration-error
               :message (format nil "format v4 rejects retired event type ~a"
                                (%type-text type))))
      (cond
        ((eq type :request/header)
         (unless (and (is-session-format-json-object data)
                      (is-session-format-json-object (%field data :header)))
           (error 'session-format-error
                  :message "format v4 request/header requires data and header objects"))
         (when (%member-present-p (%field data :header) :system)
           (error 'session-format-error
                  :message "format v4 request/header rejects retired header.system")))
        ((not (is-session-format-json-object data)) nil)
        (t
         (let ((subject (format nil "format v4 ~a at seq ~a content"
                                (%type-text type) (%field row :seq))))
           (case type
             (:user/message (%retired-content (%field data :content) subject))
             ((:developer/message :assistant/message :team/message/queued)
              (%retired-message-content (%field data :message) subject))
             ((:agent/inbox/spliced :session/title-llm-request)
              (let ((messages (%field data
                                      (if (eq type :agent/inbox/spliced)
                                          :inserted :messages))))
                (when (%array-p messages)
                  (loop for message across messages
                        do (%retired-message-content message subject)))))
             (:compaction/summary
              (%retired-content (%field data :summary) subject)
              (%retired-content (%field data :raw-output) subject))
             (:tool/ptc-dispatch
              (%retired-content (%field data :content) subject))
             (t nil))
           (when (member type '(:assistant/message :assistant/attempt) :test #'eq)
             (%retired-stream (%field data :stream) subject))))))
    nil))
