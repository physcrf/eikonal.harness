;;;; content.lisp --- V3 content tags and request-tool fields admitted before V4
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/content.ts.
;;;;
;;;; Released V3 lets a producer push any content-block tag into a declared content
;;;; slot.  V4 namespaces the tags it does not define (`plugin:<tag>`) so a future
;;;; block type cannot collide with the built-in vocabulary, and refuses the
;;;; V4-only `deferLoading' marker on a V3 request tool.  Everything the migration
;;;; cannot interpret — tool arguments, replay state, schema parameters, nested
;;;; extension values — stays opaque.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Tags are keywords and namespacing is `:PLUGIN:<tag>'
;;;;     A decoded row's block and chunk tags are keywords; a row that reached the
;;;;     converter without decoding may still hold the wire string, and %TYPE-TAG
;;;;     admits both and answers the keyword.  The namespaced tag is that keyword
;;;;     with a PLUGIN: prefix.
;;;;   Identity is EQ
;;;;     An unchanged block, chunk, message, content vector, or stream answers the
;;;;     original object, which is how the original's `===' checks are written.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +v3-block-types+ '(:text :reasoning :image :file :tool-call :tool-result)
  :test #'equalp
  :documentation "The block tags released V3 defines; every other tag is namespaced.")

(defun %namespaced-tag (tag)
  "TAG as its V4 `plugin:' namespaced keyword."
  (intern (string-upcase (format nil "PLUGIN:~a" (string-downcase (symbol-name tag))))
          :keyword))

(defun %migrate-block (value subject)
  "VALUE as one content block with its tag admitted for V4.

A block that is not an object, or that carries no tag, refuses.  A defined tag is
answered unchanged; any other tag is answered as a copy whose `:TYPE' is the
namespaced keyword."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a requires content blocks with string type tags"
                            subject)))
  (let ((tag (%type-tag (%field value :type) subject)))
    (if (member tag +v3-block-types+ :test #'eq)
        value
        (%with-field value :type (%namespaced-tag tag)))))

(defun migrate-v3-content (value subject)
  "VALUE admitted as a content array and converted block by block.

Answers the same vector when every block kept its identity."
  (unless (%array-p value)
    (error 'session-format-error
           :message (format nil "~a content must be an array" subject)))
  (let* ((length (length value))
         (mapped (make-array length))
         (unchanged t))
    (loop for index below length
          for block = (aref value index)
          do (let ((converted (%migrate-block
                               block (format nil "~a[~d]" subject index))))
               (setf (aref mapped index) converted)
               (unless (eq converted block)
                 (setf unchanged nil))))
    (if unchanged value mapped)))

(defun %migrate-message (message subject)
  "MESSAGE with its content converted, or MESSAGE itself when nothing changed."
  (let* ((content (%field message :content))
         (converted (migrate-v3-content content subject)))
    (if (eq converted content)
        message
        (%with-field message :content converted))))

(defun %migrate-chunk (value subject)
  "One stream chunk with its block tag admitted, or VALUE unchanged."
  (if (not (is-session-format-json-object value))
      value
      (let ((type (%type-tag (%field value :type) (format nil "~a type" subject))))
        (case type
          (:block-end
           (let* ((block (%field value :block))
                  (converted (%migrate-block block (format nil "~a.block" subject))))
             (if (eq converted block)
                 value
                 (%with-field value :block converted))))
          (:block-start
           (let* ((original (%field value :block-type))
                  (tag (%type-tag original (format nil "~a blockType" subject)))
                  (converted (if (member tag +v3-block-types+ :test #'eq)
                                 tag
                                 (%namespaced-tag tag))))
             (if (eq converted tag)
                 value
                 (%with-field value :block-type converted))))
          (t value)))))

(defun %migrate-content-slot (data key subject)
  "DATA with KEY's content converted, or DATA itself when nothing changed."
  (let ((content (%field data key)))
    (if (not (%member-present-p data key))
        data
        (let ((converted (migrate-v3-content content (format nil "~a.~a"
                                                             subject (%text key)))))
          (if (eq converted content) data (%with-field data key converted))))))

(defun %assert-v3-tools (data subject)
  "Refuse a V3 request tool that carries the V4-only `deferLoading' marker."
  (let* ((header (%field data :header))
         (tools (and (is-session-format-json-object header) (%field header :tools))))
    (when (%array-p tools)
      (loop for index below (length tools)
            for tool = (aref tools index)
            when (and (is-session-format-json-object tool)
                      (%member-present-p tool :defer-loading))
              do (error 'session-format-unsupported-migration-error
                        :message (format nil
                                         "~a.header.tools[~d] contains deferLoading, which is only defined in V4"
                                         subject index))))))

(defun migrate-v3-event-content (event)
  "Convert EVENT's declared V3 content tags after canonical result lifting.

Every coordinate and unrelated member is retained, and an event whose content
needed no conversion is answered unchanged."
  (let* ((subject (format nil "format v3 ~a at seq ~a"
                          (%type-text (%field event :type)) (%field event :seq)))
         (mapped (map-event-messages
                  event (lambda (message) (%migrate-message message subject)))))
    (if (not (is-session-format-json-object (%field mapped :data)))
        mapped
        (let* ((type (%field mapped :type))
               (original (%field mapped :data))
               (data original))
          (case type
            (:compaction/summary
             (setf data (%migrate-content-slot data :summary subject))
             (when (%member-present-p data :raw-output)
               (setf data (%migrate-content-slot data :raw-output subject))))
            (:tool/ptc-dispatch
             (setf data (%migrate-content-slot data :content subject)))
            (:team/message/queued
             (let ((message (%field data :message)))
               (when (is-session-format-json-object message)
                 (let ((converted (%migrate-message message subject)))
                   (unless (eq converted message)
                     (setf data (%with-field data :message converted)))))))
            (t nil))
          (when (eq type :request/header)
            (%assert-v3-tools data subject))
          (when (and (member type '(:assistant/message :assistant/attempt) :test #'eq)
                     (%array-p (%field data :stream)))
            (let* ((stream (%field data :stream))
                   (length (length stream))
                   (converted (make-array length))
                   (changed nil))
              (loop for index below length
                    for entry = (aref stream index)
                    do (let ((result
                               (if (and (is-session-format-json-object entry)
                                        (eq (%field entry :type) :chunk))
                                   (let* ((chunk (%field entry :chunk))
                                          (migrated (%migrate-chunk
                                                     chunk
                                                     (format nil "~a.stream[~d]"
                                                             subject index))))
                                     (if (eq migrated chunk)
                                         entry
                                         (%with-field entry :chunk migrated)))
                                   entry)))
                         (setf (aref converted index) result)
                         (unless (eq result entry) (setf changed t))))
              (when changed
                (setf data (%with-field data :stream converted)))))
          (if (eq data original)
              mapped
              (%with-data mapped data))))))
