;;;; message-sources.lisp --- native V4 producer attribution
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/message-sources.ts.
;;;;
;;;; Two admission checks: every declared durable message slot of a native V4 event
;;;; must carry a producer-owned source kind, and a parsed physical row must not
;;;; retain a released `plugin' wrapper even when an earlier row-level failure made
;;;; the row recoverable.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A source kind is a keyword
;;;;     The logical events this port decodes spell `kind' as a keyword, so the
;;;;     producer-owned test is "present and not :PLUGIN"; a string `"plugin"'
;;;;     from an unconverted row is refused the same way.
;;;;   The row's shape is a plist
;;;;     `row.data.message', `row.data.inserted', and the rest are the same
;;;;     members with keyword keys, and `isSessionFormatJsonObject' admits the
;;;;     empty object.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %producer-owned-kind-p (kind)
  "Whether KIND is a producer-owned source kind: present and not the V3 wrapper."
  (and kind
       (not (eq kind :plugin))
       (not (equal kind "plugin"))
       (or (keywordp kind) (and (stringp kind) (plusp (length kind))))))

(defun %assert-message-source (message)
  "Refuse MESSAGE unless its `:SOURCE' carries a producer-owned kind, then answer it."
  (let* ((source (%field message :source))
         (kind (and (is-session-format-json-object source) (%field source :kind))))
    (unless (and (is-session-format-json-object source)
                 (%producer-owned-kind-p kind))
      (error 'session-format-error
             :message "format v4 message requires a producer-owned source kind"))
    message))

(defun assert-v4-message-sources (event)
  "Validate producer attribution in every declared durable message slot of EVENT."
  (map-event-messages event (lambda (message)
                              (%assert-message-source message)
                              message)))

;;; ---------------------------------------------------------------------------
;;; Row admission
;;; ---------------------------------------------------------------------------

(defun %row-messages (data type)
  "The message positions TYPE declares in DATA, as a vector, or NIL.

A message slot is always one element (`user/message' carries the payload itself,
the other single-message events their `:MESSAGE'); the two array events carry
their array.  An array-member slot that is not an array is skipped, which is
the original's early return."
  (case type
    (:user/message (vector data))
    ((:system/message :assistant/message :tool/result)
     (vector (%field data :message)))
    (:agent/inbox/spliced
     (let ((inserted (%field data :inserted)))
       (and (%array-p inserted) inserted)))
    (:session/title-llm-request
     (let ((messages (%field data :messages)))
       (and (%array-p messages) messages)))
    (t nil)))

(defun assert-v4-source-row-admission (row)
  "Refuse a parsed physical ROW that still carries a released plugin wrapper.

Only rows that name a declared message position are inspected; a message that is
not an object is left to decoding, which is the original's own division.  A wrapper
is refused with the same sentence a native V4 message gets."
  (when (is-session-format-json-object row)
    (let ((data (%field row :data)))
      (when (is-session-format-json-object data)
        (let ((messages (%row-messages data (%field row :type))))
          (when messages
            (loop for index below (length messages)
                  for message = (aref messages index)
                  when (is-session-format-json-object message)
                    do (let ((source (%field message :source)))
                         (when (and (is-session-format-json-object source)
                                    (or (eq (%field source :kind) :plugin)
                                        (equal (%field source :kind) "plugin")))
                           (%assert-message-source message))))))))))
