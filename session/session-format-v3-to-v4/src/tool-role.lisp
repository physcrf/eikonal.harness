;;;; tool-role.lisp --- first-class tool-role messages in the V4 representation
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/tool-role.ts.
;;;;
;;;; Released V3 records a tool result as a `user' message holding exactly one
;;;; `tool-result' wrapper block, correlated with its tool source by call id.  V4
;;;; records a first-class `role: "tool"' message carrying `toolCallId', the
;;;; content blocks themselves, and an optional `isError'.  LIFT-TOOL-RESULT
;;;; performs that promotion on one row; ASSERT-V4-TOOL-RESULT-MESSAGE validates the
;;;; native shape.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Members are kebab keywords
;;;;     `toolCallId' is :TOOL-CALL-ID, `isError' is :IS-ERROR, and the extension
;;;;     keys the converter synthesizes are `:PLUGIN:<owner>:<kebab-member>'
;;;;     keywords.  They are internal names, never wire fields.
;;;;   Presence is a plist walk
;;;;     `isError !== undefined' is %MEMBER-PRESENT-P, because NIL is JSON false
;;;;     here and an indexed read cannot tell false from absent.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +wrapper-fields+ '(:type :tool-call-id :content :is-error)
  :test #'equalp
  :documentation "The released `tool-result' wrapper's own members.

Everything else a row carries is preserved under
`:PLUGIN:RESULT:<member>', so an extension's field cannot collide with the
message's own.")
(alexandria:define-constant +tool-message-fields+ '(:id :role :source :content)
  :test #'equalp
  :documentation "The released message members the promotion consumes.

Everything else is preserved under `:PLUGIN:MESSAGE:<member>'.")

(defun %extension-key (owner key)
  "The namespaced key a preserved OWNER extension member KEY takes."
  (intern (string-upcase (format nil "PLUGIN:~a:~a" owner
                                 (string-downcase (symbol-name key))))
          :keyword))

(defun %extension-fields (value fields owner)
  "VALUE's members outside FIELDS, namespaced under OWNER."
  (if (not (consp value))
      '()
      (loop for (key item) on value by #'cddr
            unless (member key fields :test #'eq)
              append (list (%extension-key owner key) item))))

(defun %result-content (value subject)
  "VALUE admitted as a released tool-result content array.

A nested `tool-result' block has no converter, so it refuses rather than being
truncated."
  (unless (%array-p value)
    (error 'session-format-error
           :message (format nil "~a tool-result content must be an array" subject)))
  (loop for block across value
        when (and (is-session-format-json-object block)
                  (eq (%field block :type) :tool-result))
          do (error 'session-format-unsupported-migration-error
                    :message (format nil
                                     "~a contains a nested tool-result unsupported by this converter"
                                     subject)))
  value)

(defun lift-tool-result (event)
  "Lift one released-V3 wrapper `tool/result' row into the first-class V4 message.

The wrapper is validated before it is dropped, so malformed historical content is
rejected instead of silently truncated.  A row that is not a wrapper tool result is
answered unchanged."
  (if (or (not (eq (%field event :type) :tool/result))
          (not (is-session-format-json-object (%field event :data))))
      event
      (let* ((data (%field event :data))
             (message (%field data :message)))
        (if (or (not (is-session-format-json-object message))
                (not (eq (%field message :role) :user)))
            event
            (let* ((source (%field message :source))
                   (call-id (and (is-session-format-json-object source)
                                 (%field source :call-id)))
                   (content (%field message :content))
                   (block (and (%array-p content)
                               (= 1 (length content))
                               (aref content 0)))
                   (wrapper (and (is-session-format-json-object block) block))
                   (id (%field message :id))
                   (subject (format nil "format v3 ~a at seq ~a"
                                    (%type-text (%field event :type))
                                    (%field event :seq))))
              (unless (and (stringp id) (plusp (length id))
                           (is-session-format-json-object source)
                           (eq (%field source :kind) :tool)
                           (stringp call-id) (plusp (length call-id))
                           wrapper
                           (eq (%field wrapper :type) :tool-result)
                           (equal (%field wrapper :tool-call-id) call-id))
                (error 'session-format-error
                       :message (format nil
                                        "~a requires exactly one tool-result wrapper matching its tool source"
                                        subject)))
              (let ((is-error (%field wrapper :is-error)))
                (when (and (%member-present-p wrapper :is-error)
                           (not (null is-error))
                           (not (eq is-error t)))
                  (error 'session-format-error
                         :message (format nil "~a tool-result isError must be boolean"
                                          subject)))
                (let ((target
                        (append (list :role :tool
                                      :source source
                                      :tool-call-id call-id
                                      :content (%result-content (%field wrapper :content)
                                                                subject))
                                (when (%member-present-p wrapper :is-error)
                                  (list :is-error is-error))
                                (list :id id)
                                (%extension-fields message +tool-message-fields+ "message")
                                (%extension-fields wrapper +wrapper-fields+ "result"))))
                  (let ((copy (copy-list event)))
                    (setf (getf copy :data)
                          (let ((data-copy (copy-list data)))
                            (setf (getf data-copy :message) target)
                            data-copy))
                    copy))))))))

(defun assert-v4-tool-result-message (event)
  "Validate EVENT's native V4 first-class tool-role message, when it carries one."
  (when (eq (%field event :type) :tool/result)
    (let* ((data (%field event :data))
           (subject (format nil "format v4 tool/result at seq ~a" (%field event :seq))))
      (unless (is-session-format-json-object data)
        (error 'session-format-error
               :message (format nil "~a data must be an object" subject)))
      (let* ((message (%field data :message))
             (id (and (is-session-format-json-object message) (%field message :id)))
             (role (and (is-session-format-json-object message) (%field message :role)))
             (tool-call-id (and (is-session-format-json-object message)
                                (%field message :tool-call-id)))
             (source (and (is-session-format-json-object message) (%field message :source)))
             (source-call-id (and (is-session-format-json-object source)
                                  (%field source :call-id)))
             (is-error (and (is-session-format-json-object message)
                            (%field message :is-error)))
             (content (and (is-session-format-json-object message)
                           (%field message :content))))
        (unless (is-session-format-json-object message)
          (error 'session-format-error
                 :message (format nil "~a message must be an object" subject)))
        (unless (and (stringp id) (plusp (length id)))
          (error 'session-format-error
                 :message (format nil "~a requires a first-class message with a string id"
                                  subject)))
        (unless (eq role :tool)
          (error 'session-format-error
                 :message (format nil "~a requires a tool-role message" subject)))
        (unless (and (stringp tool-call-id) (plusp (length tool-call-id))
                     (equal source-call-id tool-call-id))
          (error 'session-format-error
                 :message (format nil "~a requires toolCallId matching its tool source"
                                  subject)))
        (unless (and (is-session-format-json-object source)
                     (eq (%field source :kind) :tool))
          (error 'session-format-error
                 :message (format nil "~a requires a tool source" subject)))
        (unless (%array-p content)
          (error 'session-format-error
                 :message (format nil "~a requires array content" subject)))
        (loop for block across content
              when (and (is-session-format-json-object block)
                        (eq (%field block :type) :tool-result))
                do (error 'session-format-error
                          :message (format nil
                                           "~a content must not contain a released tool-result wrapper"
                                           subject)))
        (when (and (%member-present-p message :is-error)
                   (not (null is-error))
                   (not (eq is-error t)))
          (error 'session-format-error
                 :message (format nil "~a isError must be boolean when present" subject)))
        (when (and (%member-present-p data :error)
                   (not (eq is-error t)))
          (error 'session-format-error
                 :message (format nil "~a carries error metadata for a non-error tool result"
                                  subject)))))))
