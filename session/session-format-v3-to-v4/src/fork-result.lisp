;;;; fork-result.lisp --- native fork-generated not-started results
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/fork-result.ts.
;;;;
;;;; A fork closes an open step by appending a `TOOL_NOT_STARTED' result for each
;;;; unanswered call.  Its identity is generated deterministically —
;;;; `forked-tool-result-<callId>-<seq>' — so replay recognizes the same result
;;;; rather than mistaking it for a model-visible repair.  A replacement result
;;;; keeps the identity of the event it replaced, which is why its suffix must name
;;;; an earlier sequence than the row carrying it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Tags and members are keywords
;;;;     `TOOL_NOT_STARTED' is a string because tool-error codes are strings
;;;;     throughout this port; `surfaceOp'/`sourceEventSeqs' are :SURFACE-OP and
;;;;     :SOURCE-EVENT-SEQS, and `op: "replace"' is :OP :REPLACE.
;;;;   The suffix is parsed once
;;;;     `Number(suffix)' with the safe-integer guard is PARSE-INTEGER plus the
;;;;     shared count admission, stated once instead of inline twice.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +forked-result-prefix+ "forked-tool-result-"
  :test #'equalp
  :documentation "The generated identity's fixed prefix.")

(defun %all-digits-p (text)
  "Whether TEXT is a decimal integer with no sign and no leading zero (zero itself
is \"0\")."
  (and (plusp (length text))
       (or (string= text "0")
           (and (not (char= (char text 0) #\0))
                (every #'digit-char-p text)))))

(defun assert-v4-fork-result (row)
  "Validate ROW's fork-generated not-started result, without changing it.

A row that is not a tool result, or not a generated not-started result, passes.
The accepted shape binds the identity's suffix to the row's sequence (`append') or
to an earlier replaced sequence (`replace'), and requires the matching surface
metadata."
  (when (and (is-session-format-json-object row)
             (eq (%field row :type) :tool/result))
    (let* ((data (%field row :data))
           (error (and (is-session-format-json-object data) (%field data :error)))
           (message (and (is-session-format-json-object data) (%field data :message))))
      (when (and (is-session-format-json-object error)
                 (equal (%field error :code) "TOOL_NOT_STARTED")
                 (is-session-format-json-object message)
                 (stringp (%field message :id))
                 (let ((id (%field message :id)))
                   (and (>= (length id) (length +forked-result-prefix+))
                        (string= +forked-result-prefix+
                                 (subseq id 0 (length +forked-result-prefix+))))))
        (let* ((id (%field message :id))
               (source (%field message :source))
               (call-id (and (is-session-format-json-object source)
                             (%field source :call-id)))
               (prefix (format nil "~a~a-" +forked-result-prefix+ call-id))
               (suffix (and (>= (length id) (length prefix))
                            (subseq id (length prefix))))
               (operation (%field row :surface-op))
               (replacement (and (is-session-format-json-object operation)
                                 (eq (%field operation :op) :replace)))
               (sequence (and suffix (%all-digits-p suffix)
                              (parse-integer suffix)))
               (content (%field message :content))
               (text (and (%array-p content) (= 1 (length content))
                          (aref content 0)))
               (source-event-seqs (%field row :source-event-seqs))
               (seq (%field row :seq)))
          (unless (and (stringp call-id)
                       (stringp id) (>= (length id) (length prefix))
                       (string= prefix (subseq id 0 (length prefix)))
                       (%all-digits-p suffix)
                       sequence
                       (<= sequence 9007199254740991)
                       (if replacement
                           (and (numberp seq) (< sequence seq))
                           (eql sequence seq))
                       (equal (%field error :name) "ToolNotStartedError")
                       (if replacement
                           (and (%array-p source-event-seqs)
                                (= 1 (length source-event-seqs))
                                (eql (aref source-event-seqs 0) sequence))
                           (and (not (%member-present-p row :source-event-seqs))
                                (eq operation :append)))
                       (eq (%field message :role) :tool)
                       (eq (%field message :is-error) t)
                       (equal (%field message :tool-call-id) call-id)
                       (is-session-format-json-object source)
                       (eq (%field source :kind) :tool)
                       (is-session-format-json-object text)
                       (eq (%field text :type) :text)
                       (stringp (%field text :text)))
            (error 'session-format-error
                   :message "invalid V4 not-started fork result")))))))
