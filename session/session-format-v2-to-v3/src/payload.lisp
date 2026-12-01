;;;; payload.lisp --- audited V2 admission and V3 payload validation
;;;;
;;;; Port of packages/session/session-format-v2-to-v3/src/payload.ts.
;;;;
;;;; Two boundaries meet here.  The V2 boundary decides whether a released-v2
;;;; event can be promoted at all: its disposition has to be in the frozen
;;;; inventory, its envelope has to carry exactly the members a v2 row may
;;;; carry, and its owned content, message source, and feedback payloads have to
;;;; be ones the promotion preserves.  The V3 boundary decides whether a
;;;; canonical event is one a current reader may hand on, with the PTC names,
;;;; the surface operation fields, and the retired `header.system' member all
;;;; checked.  A third entry point, `canonicalizeTransformedEvent', is the bridge:
;;;; it rewrites a transformed event's V2 replacement coordinates into V3's and
;;;; drops the empty request-header optionals, then re-checks the answer as V3.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A discriminant is a keyword
;;;;     Upstream every discriminant is a string.  Here the reader interns the
;;;;     values this port's Session vocabulary switches on — an event type, a
;;;;     content-block type, a message-source kind, a rating — so those are
;;;;     keywords and every membership test is EQ.  A `typeof … === "string"'
;;;;     guard becomes KEYWORDP and a `JSON.stringify' of a discriminant becomes
;;;;     %KEY-TEXT.
;;;;   A member name in a refusal is the wire's spelling
;;;;     `keys' names the member it refuses, and this port's keys are kebab
;;;;     keywords, so %MEMBER-NAME recovers the lower camel case the released log
;;;;     wrote.
;;;;   `Object.keys … .length' is %OBJECT-LENGTH
;;;;     The empty object is +EMPTY-OBJECT+ here, where GETF would fail, so the
;;;;     length is asked through one helper.
;;;;   An absent member is %MEMBER-PRESENT-P
;;;;     NIL is JSON false here, so a present-and-false member cannot be told
;;;;     from an absent one by an indexed read.
;;;;   The generated system id is not built here
;;;;     See `migration.lisp'.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

;;; ---------------------------------------------------------------------------
;;; The frozen vocabularies
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +surface-types+ '(:system/message :user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types that extend or replace the current surface span.")

(alexandria:define-constant +source-kinds+ '(:user :plugin :model :tool :agent-instructions :session-reference
    :team-message :goal :skill-invocation :skill-catalog :coordinator
    :subagent-report :subagent-settled :webhook :agent-message)
  :test #'equalp
  :documentation "The message-source kinds a V2 promotion can classify.")

(alexandria:define-constant +content-kinds+ '(:text :reasoning :image :file :tool-call :tool-result)
  :test #'equalp
  :documentation "The content-block kinds a V2 promotion can classify.")

;;; ---------------------------------------------------------------------------
;;; The shared shape checks
;;; ---------------------------------------------------------------------------

(defun %keys (value required optional label)
  "Require every member in REQUIRED and no member outside REQUIRED and OPTIONAL.

LABEL names the subject in either refusal.  The missing member is reported before
the unexpected one, which is the order the original checks them in."
  (let ((missing (loop for key in required
                       unless (%member-present-p value key) return key)))
    (when missing
      (error 'session-format-error
             :message (format nil "~a lacks required field ~a" label (%member-name missing)))))
  (let ((unexpected (loop for key in (%object-keys value)
                          unless (or (member key required :test #'eq)
                                     (member key optional :test #'eq))
                            return key)))
    (when unexpected
      (error 'session-format-error
             :message (format nil "~a has unexpected field ~a" label (%member-name unexpected)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Content
;;; ---------------------------------------------------------------------------

(defun %content-array (value label)
  "Require VALUE to be a content array, and answer it."
  (unless (%array-p value)
    (error 'session-format-error
           :message (format nil "~a: content must be an array" label)))
  value)

(defun %content-kind (kind label)
  "Require KIND to be a content-block kind this promotion can classify."
  (unless (and (keywordp kind) (member kind +content-kinds+ :test #'eq))
    (error 'session-format-unsupported-migration-error
           :message (format nil "~a: cannot safely transform unclassified message content kind ~a"
                            label (%key-text kind))))
  nil)

(defun %content-block (value label)
  "Validate one content block and every block nested inside it.

A file attachment and a nested tool-result are audited here because the promoted
message keeps them; every other block reuses the frozen released payload rules
through a one-block synthetic user message, which is the original's `probe'."
  (let ((block (%record value label)))
    (%content-kind (getf block :type) label)
    (when (eq (getf block :type) :tool-result)
      (unless (%array-p (getf block :content))
        (error 'session-format-error
               :message (format nil "~a.content: invalid message content kind \"tool-result\": content must be an array"
                                label)))
      (%content-kinds (getf block :content) (format nil "~a.content" label)))
    (when (eq (getf block :type) :file)
      (let ((file-label (format nil "~a kind \"file\"" label)))
        (%keys block '(:type :attachment) nil file-label)
        (let ((attachment (%record (getf block :attachment)
                                   (format nil "~a attachment" file-label))))
          (%keys attachment '(:attachment-id :name :bytes) nil
                 (format nil "~a attachment" file-label))
          (unless (and (stringp (getf attachment :attachment-id))
                       (plusp (length (getf attachment :attachment-id)))
                       (stringp (getf attachment :name)))
            (error 'session-format-error
                   :message (format nil "~a: file attachment requires attachmentId and name"
                                    file-label)))
          (session-format-count (getf attachment :bytes)
                                (format nil "~a attachment bytes" file-label))))
      (return-from %content-block nil))
    (let* ((leaf (if (eq (getf block :type) :tool-result)
                     (let ((copy (copy-list block)))
                       (setf (getf copy :content) #())
                       copy)
                     block))
           (probe (list :type :user/message :seq 0 :time 0
                        :data (list :id "content-admission" :role :user
                                    :source (list :kind :user)
                                    :content (vector leaf)))))
      (handler-case (assert-released-payload-semantics probe 2)
        (error (condition)
          (error 'session-format-error
                 :message (format nil "~a: invalid message content kind ~a: ~a"
                                  label (%key-text (getf block :type))
                                  (princ-to-string condition)))))))
  nil)

(defun %content-kinds (content label)
  "Validate every block of the content array CONTENT."
  (let ((values (%content-array content label)))
    (loop for index from 0 below (length values)
          do (%content-block (aref values index) (format nil "~a[~d]" label index)))
    values))

(defun %assert-owned-content (event data)
  "Validate the content EVENT and DATA own, which a promotion keeps verbatim."
  (let* ((type (getf event :type))
         (seq (getf event :seq))
         (label (format nil "format v2 ~a at seq ~a data" (%text type) (%text seq))))
    (case type
      ((:user/message :tool/code-dispatch)
       (%content-kinds (getf data :content) (format nil "~a.content" label)))
      ((:assistant/message :tool/result :team/message/queued)
       (%content-kinds (%field (%record (%field data :message)
                                        (format nil "~a.message" label))
                               :content)
                       (format nil "~a.message.content" label)))
      ((:agent/inbox/spliced :session/title-llm-request)
       (let* ((field (if (eq type :agent/inbox/spliced) :inserted :messages))
              (content (%content-array (%field data field)
                                       (format nil "~a.~a" label (%member-name field)))))
         (loop for index from 0 below (length content)
               for path = (format nil "~a.~a[~d]" label (%member-name field) index)
               do (%content-kinds (%field (%record (aref content index) path) :content)
                                  (format nil "~a.content" path)))))
      (:compaction/summary
       (%content-kinds (getf data :summary) (format nil "~a.summary" label))
       (when (%member-present-p data :raw-output)
         (%content-kinds (getf data :raw-output) (format nil "~a.rawOutput" label)))))
    (when (member type '(:assistant/message :assistant/attempt) :test #'eq)
      (let ((content (%content-array (getf data :stream) (format nil "~a.stream" label))))
        (loop for index from 0 below (length content)
              for path = (format nil "~a.stream[~d]" label index)
              for entry = (%record (aref content index) path)
              do (when (eq (getf entry :type) :chunk)
                   (let ((chunk (%record (getf entry :chunk)
                                         (format nil "~a.chunk" path))))
                     (when (eq (getf chunk :type) :block-end)
                       (%content-block (getf chunk :block)
                                       (format nil "~a.chunk.block" path)))
                     (when (eq (getf chunk :type) :block-start)
                       (%content-kind (getf chunk :block-type)
                                      (format nil "~a.chunk.blockType" path))))))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Message sources
;;; ---------------------------------------------------------------------------

(defun %assert-source (message)
  "Require MESSAGE's source to be one this promotion can classify."
  (let ((source (%record (%field message :source) "message source")))
    (unless (and (keywordp (%field source :kind))
                 (member (%field source :kind) +source-kinds+ :test #'eq))
      (error 'session-format-unsupported-migration-error
             :message "cannot safely transform unclassified message source"))
    (when (eq (%field source :kind) :agent-message)
      (%keys source '(:kind :form :sender-session-id) nil "agent-message source")
      (unless (and (eq (%field source :form) :relay)
                   (stringp (%field source :sender-session-id))
                   (plusp (length (%field source :sender-session-id))))
        (error 'session-format-error
               :message "agent-message source requires relay form and senderSessionId"))))
  nil)

(defun %string-prefix-p (prefix value)
  "Whether VALUE begins with PREFIX."
  (and (<= (length prefix) (length value))
       (string= prefix value :end2 (length prefix))))

(defun %decimal-digits-p (text)
  "Whether TEXT is `0' or a non-zero digit string, which is the original's
`/^(0|[1-9]\\d*)$/'."
  (and (plusp (length text))
       (if (string= text "0")
           t
           (and (not (char= (char text 0) #\0))
                (every #'digit-char-p text)))))

(defun %is-repair-identity (id call-id)
  "Whether ID is the canonical TOOL_NOT_STARTED repair identity for CALL-ID."
  (and (stringp call-id)
       (let ((prefix (format nil "interrupted-tool-result-~a-" call-id)))
         (and (stringp id)
              (%string-prefix-p prefix id)
              (let ((suffix (subseq id (length prefix))))
                (and (%decimal-digits-p suffix)
                     (%safe-integer-p (parse-integer suffix))))))))

;;; ---------------------------------------------------------------------------
;;; Feedback
;;; ---------------------------------------------------------------------------

(defun %assert-feedback (type data)
  "Validate one feedback payload, which the V2 inventory does not classify but
the promotion preserves."
  (%keys data (if (eq type :feedback/message-put)
                  '(:session-id :item)
                  '(:session-id :message-id))
         nil (%text type))
  (unless (stringp (getf data :session-id))
    (error 'session-format-error :message "feedback sessionId must be a string"))
  (when (eq type :feedback/message-delete)
    (unless (stringp (getf data :message-id))
      (error 'session-format-error :message "feedback messageId must be a string"))
    (return-from %assert-feedback nil))
  (let ((item (%record (getf data :item) "feedback item")))
    (%keys item '(:message-id :rating :version :created-at :updated-at)
           '(:note) "feedback item")
    (dolist (key '(:message-id :version))
      (unless (stringp (getf item key))
        (error 'session-format-error
               :message (format nil "feedback ~a must be a string" (%member-name key)))))
    (unless (member (getf item :rating) '(:positive :negative) :test #'eq)
      (error 'session-format-error :message "invalid feedback rating"))
    (when (and (%member-present-p item :note)
               (not (stringp (getf item :note))))
      (error 'session-format-error :message "feedback note must be a string"))
    (session-format-count (getf item :created-at) "feedback createdAt")
    (session-format-count (getf item :updated-at) "feedback updatedAt"))
  nil)

;;; ---------------------------------------------------------------------------
;;; V2 event admission
;;; ---------------------------------------------------------------------------

(defun assert-event (event version)
  "Validate one event at the VERSION boundary.

VERSION is 2 for a released source event and 3 for a canonical target event; the
V3 branch delegates to ASSERT-V3-EVENT."
  (if (eql version 3)
      (assert-v3-event event)
      (let* ((type (getf event :type))
             (disposition (released-v2-event-disposition type))
             (feedback (member type '(:feedback/message-put :feedback/message-delete)
                               :test #'eq))
             (surface (member type +surface-types+ :test #'eq)))
        (when (and (null disposition) (not feedback))
          (error 'session-format-unsupported-migration-error
                 :message (format nil "format v2 to v3 cannot safely transform unclassified event ~a"
                                  (%text type))))
        (%keys event '(:type :seq :time :data)
               (if surface '(:ignorable :source-event-seqs :surface-op) '(:ignorable))
               (%text type))
        (session-format-count (getf event :seq) "event seq")
        (session-format-safe-integer (getf event :time) "event time")
        (when (and (%member-present-p event :ignorable)
                   (not (eq (getf event :ignorable) t)))
          (error 'session-format-error :message "ignorable must be true"))
        (when surface
          (assert-released-surface-metadata event (getf event :seq) type :forbid-assistant)
          (unless (%member-present-p event :surface-op)
            (error 'session-format-error
                   :message (format nil "~a requires surfaceOp" (%text type)))))
        (let ((data (%record (getf event :data) (format nil "~a data" (%text type)))))
          (if feedback
              (%assert-feedback type data)
              (progn
                (%keys data (getf disposition :required) (getf disposition :optional)
                       (format nil "~a data" (%text type)))
                (%assert-owned-content event data)
                (unless (eq type :assistant/attempt)
                  (assert-released-payload-semantics event version))
                (when (member type '(:assistant/message :assistant/attempt) :test #'eq)
                  (dolist (coordinate '(:turn :step))
                    (when (zerop (session-format-count (getf data coordinate)
                                                       (%member-name coordinate)))
                      (error 'session-format-error
                             :message (format nil "~a must be positive"
                                              (%member-name coordinate))))))
                (when (and (eq type :session/end-seed)
                           (%member-present-p data :inherited)
                           (not (eq (getf data :inherited) t)))
                  (error 'session-format-error :message "session/end-seed inherited must be true"))
                (when (eq type :user/message) (%assert-source data))
                (when (member type '(:assistant/message :tool/result) :test #'eq)
                  (%assert-source (%record (getf data :message) "message")))
                (when (and (eq type :tool/result)
                           (is-session-format-json-object (getf data :error))
                           (equal (getf (getf data :error) :code) "TOOL_NOT_STARTED"))
                  (let* ((message (%record (getf data :message) "tool result message"))
                         (source (%record (getf message :source) "tool result source")))
                    (unless (%is-repair-identity (getf message :id) (getf source :call-id))
                      (error 'session-format-error
                             :message "TOOL_NOT_STARTED repair requires its canonical historical message id"))))
                (when (member type '(:agent/inbox/spliced :session/title-llm-request)
                              :test #'eq)
                  (let ((messages (getf data (if (eq type :agent/inbox/spliced)
                                                 :inserted
                                                 :messages))))
                    (loop for message across messages do (%assert-source message)))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; V3 event admission and validation
;;; ---------------------------------------------------------------------------

(defun assert-v3-event-admission (event)
  "Refuse a required retired PTC tag without interpreting native payloads."
  (let ((type (%field event :type)))
    (when (and (member type '(:tool/code-dispatch-start :tool/code-dispatch) :test #'eq)
               (not (eq (%field event :ignorable) t)))
      (error 'session-format-unsupported-migration-error
             :message (format nil "format v3 contains unknown event type ~a at seq ~a"
                              (%key-text type) (%text (%field event :seq))))))
  nil)

(defun %assert-system (data)
  "Validate one native V3 system/message payload."
  (%keys data '(:turn :step :message) nil "system/message data")
  (dolist (coordinate '(:turn :step))
    (when (zerop (session-format-count (getf data coordinate) (%member-name coordinate)))
      (error 'session-format-error
             :message (format nil "~a must be positive" (%member-name coordinate)))))
  (let ((message (%record (getf data :message) "system message")))
    (%keys message '(:id :role :source :content) nil "system message")
    (unless (and (stringp (getf message :id))
                 (plusp (length (getf message :id)))
                 (eq (getf message :role) :system))
      (error 'session-format-error
             :message "system message requires an id and system role"))
    (let ((source (%record (getf message :source) "system source")))
      (unless (and (eq (getf source :kind) :plugin)
                   (stringp (getf source :plugin))
                   (plusp (length (getf source :plugin))))
        (error 'session-format-error :message "system message requires plugin source")))
    (let ((copy (copy-list message)))
      (setf (getf copy :role) :user)
      (assert-released-payload-semantics
       (list :type :user/message :seq 0 :time 0 :data copy)
       3)))
  nil)

(defun assert-v3-structural-row (value)
  "Refuse a V3 structural payload violation in one raw or canonical row.

An ordinary row is left alone: the frozen decoder's recovery policy is what
handles those."
  (when (is-session-format-json-object value)
    (let ((type (%field value :type)))
      (cond
        ((eq type :request/header)
         (let* ((data (%record (%field value :data) "request/header data"))
                (header (%record (%field data :header) "request header")))
           (when (%member-present-p header :system)
             (error 'session-format-unsupported-migration-error
                    :message "format v3 request/header rejects retired header.system"))))
        ((eq type :system/message)
         (%assert-system (%record (%field value :data) "system/message data"))))))
  nil)

(defun %assert-canonical-payload (event)
  "Refuse the two canonical payload violations a V3 event may still carry."
  (let* ((type (getf event :type))
         (subject (format nil "format v3 ~a at seq ~a" (%text type) (%text (getf event :seq)))))
    (when (eq type :request/header)
      (let* ((data (%record (getf event :data) (format nil "~a data" subject)))
             (header (%record (getf data :header) (format nil "~a header" subject)))
             (tools (getf header :tools))
             (defaults (getf header :adapter-defaults)))
        (when (or (and (%array-p tools) (zerop (length tools)))
                  (and (is-session-format-json-object defaults)
                       (zerop (%object-length defaults))))
          (error 'session-format-error
                 :message (format nil "~a empty optional header fields must be omitted" subject)))))
    (when (eq type :tool/result)
      (let* ((data (%record (getf event :data) (format nil "~a data" subject)))
             (content (and (%member-present-p data :error)
                           (getf (%record (getf data :message)
                                          (format nil "~a message" subject))
                                 :content)))
             (block (and (%array-p content) (= (length content) 1) (aref content 0))))
        (when (and (%member-present-p data :error)
                   (not (and (%array-p content)
                             (= (length content) 1)
                             (is-session-format-json-object block)
                             (eq (%field block :type) :tool-result)
                             (eq (%field block :is-error) t))))
          (error 'session-format-error
                 :message (format nil "~a carries error metadata for a non-error tool result"
                                  subject)))))
    nil))

(defun assert-v3-event (event &optional known-event-types)
  "Validate one canonical V3 event.

KNOWN-EVENT-TYPES, when given, is the installed vocabulary as a predicate,
called as (FUNCALL … TYPE) and answering T or NIL; it admits a required
extension event whose payload this build interprets."
  (let* ((value (%record event "format v3 event"))
         (type (getf value :type))
         (seq (getf value :seq))
         (subject (format nil "format v3 ~a at seq ~a" (%text type) (%text seq)))
         (obsolete (member type '(:tool/code-dispatch-start :tool/code-dispatch)
                           :test #'eq))
         (surface (member type +surface-types+ :test #'eq))
         (known (and (not obsolete)
                     (or surface
                         (and (released-v2-event-disposition type) t)
                         (member type '(:tool/ptc-dispatch-start :tool/ptc-dispatch)
                                 :test #'eq)
                         (member type '(:feedback/message-put :feedback/message-delete)
                                 :test #'eq)
                         (and known-event-types (funcall known-event-types type)))))
         (opaque (not known)))
    (%keys value '(:type :seq :time :data)
           (if (or surface opaque)
               '(:ignorable :surface-op :source-event-seqs)
               '(:ignorable))
           subject)
    (unless (keywordp type)
      (error 'session-format-error :message (format nil "~a type must be a string" subject)))
    (session-format-count seq (format nil "~a seq" subject))
    (session-format-safe-integer (getf value :time) (format nil "~a time" subject))
    (when (and (%member-present-p value :ignorable)
               (not (eq (getf value :ignorable) t)))
      (error 'session-format-error
             :message (format nil "~a ignorable must be true when present" subject)))
    (when surface
      (unless (%member-present-p value :surface-op)
        (error 'session-format-error
               :message (format nil "~a requires a surfaceOp marker" subject)))
      (let ((operation (getf value :surface-op)))
        (unless (eq operation :append)
          (let ((replace (%record operation (format nil "~a surfaceOp" subject))))
            (when (or (/= (%object-length replace) 3)
                      (not (eq (getf replace :op) :replace))
                      (not (%member-present-p replace :start-seq))
                      (not (%member-present-p replace :end-seq)))
              (error 'session-format-error
                     :message (format nil "~a requires exact replace fields op/startSeq/endSeq"
                                      subject)))
            (dolist (key '(:start-seq :end-seq))
              (when (>= (session-format-count
                         (getf replace key)
                         (format nil "~a surfaceOp ~a" subject (%member-name key)))
                        seq)
                (error 'session-format-error
                       :message (format nil "~a replacement endpoints must reference earlier events"
                                        subject)))))))
      (when (and (eq type :assistant/message)
                 (%member-present-p value :source-event-seqs))
        (error 'session-format-error
               :message (format nil "~a embeds its stream and cannot carry sourceEventSeqs"
                                subject)))
      (when (%member-present-p value :source-event-seqs)
        (let ((sources (getf value :source-event-seqs)))
          (unless (and (%array-p sources) (plusp (length sources)))
            (error 'session-format-error
                   :message (format nil "~a sourceEventSeqs must be a non-empty array"
                                    subject)))
          (let ((seen (make-hash-table :test #'eql)))
            (loop for index from 0 below (length sources)
                  for source-seq = (session-format-count
                                    (aref sources index)
                                    (format nil "~a sourceEventSeqs member" subject))
                  do (when (or (>= source-seq seq) (gethash source-seq seen))
                       (error 'session-format-error
                              :message (format nil "~a sourceEventSeqs must be unique earlier seqs"
                                               subject)))
                     (setf (gethash source-seq seen) t))))))
    (assert-v3-structural-row value)
    (%assert-canonical-payload value)
    nil))

;;; ---------------------------------------------------------------------------
;;; Canonicalising a transformed event
;;; ---------------------------------------------------------------------------

(defun canonicalize-transformed-event (event)
  "Rewrite a transformed event's released field names into their V3 spelling.

Only the replacement coordinates and the empty request-header optionals differ
between the two generations; both are data-only edits that leave every other
payload and reference value shared."
  (let ((target event)
        (type (%field event :type))
        (seq (%field event :seq)))
    (when (and (%member-present-p event :surface-op)
               (not (eq (%field event :surface-op) :append)))
      (let* ((operation (%record (%field event :surface-op)
                                 (format nil "format v2 ~a at seq ~a surfaceOp"
                                         (%text type) (%text seq))))
             (label (format nil "format v2 ~a at seq ~a" (%text type) (%text seq))))
        (when (or (/= (%object-length operation) 3)
                  (not (eq (%field operation :op) :replace))
                  (not (%member-present-p operation :start))
                  (not (%member-present-p operation :end)))
          (error 'session-format-error
                 :message (format nil "~a requires exact replace fields op/start/end" label)))
        (let ((copy (copy-list event)))
          (setf (getf copy :surface-op)
                (list :op :replace
                      :start-seq (session-format-count (%field operation :start)
                                                       (format nil "~a replace start" label))
                      :end-seq (session-format-count (%field operation :end)
                                                     (format nil "~a replace end" label))))
          (setf target copy))))
    (when (eq type :request/header)
      (let* ((label (format nil "format v2 request/header at seq ~a" (%text seq)))
             (data (%record (%field event :data) (format nil "~a data" label)))
             (header (%record (%field data :header) (format nil "~a header" label)))
             (drop (loop for key in (%object-keys header)
                         for value = (%field header key)
                         when (or (and (eq key :tools)
                                       (%array-p value)
                                       (zerop (length value)))
                                  (and (eq key :adapter-defaults)
                                       (is-session-format-json-object value)
                                       (zerop (%object-length value))))
                           collect key)))
        (when drop
          (let ((canonical (loop for (key value) on header by #'cddr
                                 unless (member key drop :test #'eq)
                                   append (list key value)))
                (data-copy (copy-list data))
                (target-copy (copy-list target)))
            (setf (getf data-copy :header) canonical)
            (setf (getf target-copy :data) data-copy)
            (setf target target-copy)))))
    (assert-v3-event target)
    target))
