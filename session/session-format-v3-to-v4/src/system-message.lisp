;;;; system-message.lisp --- native system-message fields checked before recovery
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/system-message.ts.
;;;;
;;;; A V4 system message's own fields are validated independently of the historical
;;;; message representations, so a row that physical recovery is about to discard
;;;; still has to be well-formed enough to name what it held.  Additional JSON
;;;; members are preserved.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Member names are kebab keywords
;;;;     `attachmentId'/`mediaType' are :ATTACHMENT-ID/:MEDIA-TYPE, and a block's
;;;;     `toolCallId' is :TOOL-CALL-ID, matching the rest of this port.
;;;;   Counts are SESSION-FORMAT-COUNT
;;;;     The original's `sessionFormatCount' is the same seam here, so a
;;;;     fractional or unsafe count refuses with the shared sentence.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +system-image-media-types+ '("image/png" "image/jpeg" "image/webp" "image/gif")
  :test #'equalp
  :documentation "The media types a system image attachment may declare.")

(defun %system-record (value subject)
  "VALUE admitted as an object, naming SUBJECT."
  (%record value (format nil "format v4 ~a" subject)))

(defun %system-string (value subject &optional nonempty)
  "Refuse VALUE unless it is a string, requiring content when NONEMPTY."
  (unless (and (stringp value) (or (not nonempty) (plusp (length value))))
    (error 'session-format-error
           :message (format nil "format v4 ~a requires a string~a"
                            subject
                            (if nonempty " with content" ""))))
  value)

(defun %system-positive (value subject)
  "Refuse VALUE unless it is a positive count."
  (when (zerop (session-format-count value (format nil "~a" subject)))
    (error 'session-format-error
           :message (format nil "format v4 ~a must be positive" subject)))
  value)

(defun %system-image (value)
  "Validate one system image attachment block."
  (let ((attachment (%system-record value "system image attachment")))
    (%system-string (%field attachment :attachment-id) "system image attachmentId" t)
    (unless (member (%field attachment :media-type) +system-image-media-types+
                    :test #'equal)
      (error 'session-format-error
             :message "format v4 system image requires a supported mediaType"))
    (session-format-count (%field attachment :bytes) "system image bytes")
    (%system-positive (%field attachment :width) "system image width")
    (%system-positive (%field attachment :height) "system image height")
    (when (%member-present-p attachment :name)
      (%system-string (%field attachment :name) "system image name"))
    (when (%member-present-p attachment :original-dimensions)
      (let ((original (%system-record (%field attachment :original-dimensions)
                                      "system image originalDimensions")))
        (%system-positive (%field original :width) "system image original width")
        (%system-positive (%field original :height) "system image original height")))))

(defun assert-v4-system-message-fields (row)
  "Validate ROW's system fields, preserving additional JSON members.

Row-level: an object whose `:TYPE' is :SYSTEM/MESSAGE.  Its data must carry a
positive turn and step and a system-role message whose content blocks state the
per-type fields; a retired `tool-result' wrapper is refused outright."
  (when (and (is-session-format-json-object row)
             (eq (%field row :type) :system/message))
    (let* ((data (%system-record (%field row :data) "system/message data")))
      (%system-positive (%field data :turn) "system/message turn")
      (%system-positive (%field data :step) "system/message step")
      (let ((message (%system-record (%field data :message) "system message")))
        (%system-string (%field message :id) "system message id" t)
        (unless (eq (%field message :role) :system)
          (error 'session-format-error
                 :message "format v4 system message requires system role"))
        (let ((content (%field message :content)))
          (unless (%array-p content)
            (error 'session-format-error
                   :message "format v4 system message requires content array"))
          (loop for value across content
                do (let ((block (%system-record value "system content block")))
                     (let ((tag (%type-tag (%field block :type)
                                           "system content type")))
                       (case tag
                       (:text (%system-string (%field block :text) "system content text"))
                       (:reasoning (%system-string (%field block :text)
                                                   "system content text"))
                       (:tool-call
                        (%system-string (%field block :id) "system tool-call id" t)
                        (%system-string (%field block :name) "system tool-call name" t)
                        (%system-string (%field block :arguments)
                                        "system tool-call arguments"))
                       (:image (%system-image (%field block :attachment)))
                       (:tool-result
                        (error 'session-format-error
                               :message
                               "format v4 system content rejects retired tool-result wrappers"))
                       (t nil))))))))))
