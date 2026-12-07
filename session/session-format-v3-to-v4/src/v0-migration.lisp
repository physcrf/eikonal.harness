;;;; migration.lisp --- the adjacent v0-to-v1 migration
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/migration.ts.
;;;;
;;;; Released v0 is the first generation; released v1 keeps its events and its
;;;; header layout and only renames the retired vocabulary.  This edge is
;;;; therefore an identity migration with one stateful stage: each source event
;;;; is normalised into the released-v1 names and shapes, its payload is
;;;; validated against the frozen released-v0 inventory, and the answer is passed
;;;; through unchanged.  The normalisation covers the retired `compact/*' and
;;;; `steering/message' names, the historical `assistant/message' provenance
;;;; member, the request-header `messagePrefix', and the identities v1 began
;;;; requiring — a message id, a retry id, and a compaction id — which are
;;;; synthesized deterministically and tracked across the run so every event of
;;;; one group shares the id.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords and state is a plist
;;;;     `event.type' is GETF :TYPE; the retired `compact/*' names are the
;;;;     keywords :COMPACT/START and the rest; `reason.kind' is a closed-vocabulary
;;;;     keyword heading a CASE.  The stage's mutable state is a plist read with
;;;;     GETF, and its two maps are hash tables.
;;;;   `typeof … === "string"' guards become name tests
;;;;     A closed-vocabulary discriminant is a keyword here and an open one a
;;;;     string, so `typeof kind === "string"' is %NAME-P.  The `agent-preset',
;;;;     `plugin', and `reason' comparisons stay the value the log spells: `plugin'
;;;;     a string, and the legacy request-header reason the keyword :FALLBACK the
;;;;     durable reader interns, which EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE's storage
;;;;     contract already reads the same way.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Presence is %MEMBER-PRESENT-P, so a member that is present and false is
;;;;     distinguished from an absent one.  `failure !== undefined' and
;;;;     `wrapped !== undefined' are presence, because JSON null is the symbol
;;;;     NULL here and neither is the absent answer.
;;;;   `JSON.stringify' is this port's writer
;;;;     The refusal messages render a value with JSON-STRINGIFY, and the
;;;;     retry-chain key joins four members.  A JS `map(JSON.stringify)' leaves an
;;;;     absent element undefined and `join'\0'' converts it to the empty string,
;;;;     which %RETRY-CHAIN reproduces by reading each member by presence.
;;;;   The two shared shape helpers are reused, not restated
;;;;     `releasedV0Record' and `assertReleasedV0Keys' are `validation-helpers.lisp's
;;;;     RELEASED-V0-RECORD and ASSERT-RELEASED-V0-KEYS; `%ARRAY-P' is
;;;;     `payload-validation.lisp's.  This file therefore carries only the
;;;;     migration's own helpers.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

;;; ---------------------------------------------------------------------------
;;; The migration's own small helpers
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +legacy-assistant-source-key+ :provenance
  :test #'equalp
  :documentation "The legacy `assistant/message' member the released-v0 source lived under.

Upstream spells the key by joining `['pro','venance']', which is how the
generator once kept the retired name out of a text search; the member is the
keyword the plist model reads it back as.")

(defun %name-p (value)
  "Whether VALUE names something: a keyword or a string.

A closed-vocabulary discriminant is a keyword here and a merge-extensible one a
string, so the original's `typeof … === \"string\"' admits both."
  (or (keywordp value) (stringp value)))

(defun %type-text (type)
  "TYPE as the log spells it, for a refusal that names an event type."
  (if (keywordp type) (string-downcase (symbol-name type)) (princ-to-string type)))

(defun %retry-chain (data)
  "The retry-chain key of one `llm/retry' payload.

The original renders `[turn, step, provider, policyKey].map(JSON.stringify)'
and joins them with a NUL byte; a member that is absent renders as the empty
string, because `Array.prototype.join' converts an absent element to one."
  (let ((parts (mapcar (lambda (key)
                         (if (%member-present-p data key)
                             (json-stringify (getf data key))
                             ""))
                       '(:turn :step :provider :policy-key))))
    (reduce (lambda (left right) (concatenate 'string left (string #\Nul) right))
            parts)))

;;; ---------------------------------------------------------------------------
;;; The migration declaration
;;; ---------------------------------------------------------------------------

(defun %migrate-v0-header (header)
  "Bump one released-v0 header to v1 without reading any event."
  (unless (eql (getf header :version) 0)
    (error 'session-format-error :message "expected format v0 header"))
  (let ((copy (copy-list header)))
    (setf (getf copy :version) 1)
    copy))

(defparameter session-format-v0-to-v1
  (define-session-format-migration
   (make-session-format-migration
    :name "@deepseek-ai/dsh-session-format-v0-to-v1"
    :from-version 0
    :to-version 1
    :migrate-header #'%migrate-v0-header
    :create-stage (lambda (input) (%create-v0-stage input))
    :validate-target-header #'assert-released-v1-header))
  "Identity format edge that promotes released v0 into released v1.")

;;; ---------------------------------------------------------------------------
;;; The stage
;;; ---------------------------------------------------------------------------

(defun %make-v0-state (input)
  "Build the mutable state one v0 stage starts from."
  (let ((source-header (getf input :source-header)))
    (unless (eql (getf source-header :version) 0)
      (error 'session-format-error :message "expected format v0 header"))
    (list :source-header source-header
          :source-cut (session-format-count (getf input :source-inherited-event-count)
                                            "format v0 inherited event count")
          :message-ids (make-hash-table :test #'eql)
          :retry-ids (make-hash-table :test #'equal)
          :compaction-id nil)))

(defun %create-v0-stage (input)
  "Build the one stage the v0-to-v1 edge has."
  (let ((state (%make-v0-state input)))
    (make-session-format-migration-stage
     :header-inherited-event-count (getf state :source-cut)
     :transform-event (lambda (event context) (%transform-v0-event state input event context))
     :transform-run (lambda (run context) (%transform-v0-run state input run context))
     :finish (lambda (context) (declare (ignore context)) (getf state :source-cut)))))

(defun %transform-v0-event (state input event context)
  "Normalise, check, and deliver one source event."
  (let ((normalized (%normalize-v0-event event (getf (getf state :source-header) :id) state)))
    (%assert-source-delivery-marker normalized input)
    (emit-event context normalized))
  nil)

(defun %transform-v0-run (state input run context)
  "Deliver one compact source run, expanding a run the released codec owns."
  (if (is-released-assistant-chunk-run run)
      (emit-run context run)
      (loop for event across (funcall (session-format-event-run-expand run))
            do (%transform-v0-event state input event context)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Normalising one event
;;; ---------------------------------------------------------------------------

(defun %normalize-v0-event (event session-id state)
  "Normalise EVENT into the released-v1 vocabulary and validate its payload."
  (let* ((named (%normalize-v0-compaction-type event)))
    (%assert-supported-legacy-type named session-id)
    (let* ((start (%normalize-v0-turn-start named session-id))
           (end (%normalize-v0-turn-end start session-id))
           (header (%normalize-v0-request-header end session-id))
           (steering (%normalize-v0-steering header session-id))
           (retry (%normalize-v0-retry steering session-id (getf state :retry-ids)))
           (compaction (%normalize-v0-compaction retry session-id state))
           (message (%normalize-v0-message compaction session-id (getf state :message-ids))))
      (unless (eq (getf message :type) :assistant/chunk)
        (assert-released-event-payload message 0))
      (let ((message-id (%v0-event-message-id message)))
        (when message-id
          (setf (gethash (getf message :seq) (getf state :message-ids)) message-id)))
      message)))

(defun %normalize-v0-compaction-type (event)
  "Rename one retired `compact/*' type to its `compaction/*' successor."
  (let ((replacement (case (getf event :type)
                       (:compact/start :compaction/start)
                       (:compact/summary :compaction/summary)
                       (:compact/end :compaction/end)
                       (:compact/prune :compaction/prune)
                       (t nil))))
    (if (null replacement)
        event
        (let ((copy (copy-list event)))
          (setf (getf copy :type) replacement)
          copy))))

(defun %assert-supported-legacy-type (event session-id)
  "Refuse the retired types and the fallback header reason a v1 build will not read."
  (when (member (getf event :type) '(:request/header-delta :mode/set) :test #'eq)
    (error 'session-format-unsupported-migration-error
           :message (format nil "session ~a contains unsupported legacy ~a event at seq ~a"
                            (json-stringify session-id)
                            (%type-text (getf event :type))
                            (getf event :seq))))
  (when (eq (getf event :type) :request/header)
    (let ((data (released-v0-record (getf event :data)
                                    (format nil "request/header ~a data" (getf event :seq)))))
      (when (eq (getf data :reason) :fallback)
        (error 'session-format-unsupported-migration-error
               :message (format nil "session ~a contains unsupported request/header reason ~a at seq ~a"
                                (json-stringify session-id)
                                (json-stringify "fallback")
                                (getf event :seq))))))
  nil)

(defun %normalize-v0-turn-start (event session-id)
  "Rename a legacy `trigger'-carrying turn start to the plain turn start."
  (if (not (eq (getf event :type) :turn/start))
      event
      (let* ((seq (getf event :seq))
             (data (released-v0-record (getf event :data)
                                       (format nil "turn/start ~a data" seq))))
        (if (not (%member-present-p data :trigger))
            event
            (progn
              (assert-released-v0-keys data '(:turn :trigger) nil
                                       (format nil "turn/start ~a data" seq))
              (let* ((turn (session-format-count (getf data :turn)
                                                 (format nil "turn/start ~a turn" seq)))
                     (trigger (released-v0-record (getf data :trigger)
                                                  (format nil "turn/start ~a trigger" seq))))
                (when (or (< turn 1)
                          (not (%name-p (getf trigger :kind)))
                          (zerop (length (string (getf trigger :kind)))))
                  (%malformed-legacy session-id :turn/start seq))
                (let ((copy (copy-list event)))
                  (setf (getf copy :data) (list :turn turn))
                  copy)))))))

(defun %normalize-v0-turn-end (event session-id)
  "Rename the retired turn-end reasons to the current `aborted'/`error' shapes."
  (if (not (eq (getf event :type) :turn/end))
      event
      (let* ((seq (getf event :seq))
             (label (format nil "turn/end ~a reason" seq))
             (data (released-v0-record (getf event :data)
                                       (format nil "turn/end ~a data" seq))))
        (assert-released-v0-keys data '(:turn :reason) nil
                                 (format nil "turn/end ~a data" seq))
        (let ((turn (session-format-count (getf data :turn)
                                          (format nil "turn/end ~a turn" seq))))
          (when (< turn 1) (%malformed-legacy session-id :turn/end seq))
          (let* ((reason (released-v0-record (getf data :reason) label))
                 (kind (getf reason :kind)))
            (unless (%name-p kind) (%malformed-legacy session-id :turn/end seq))
            (let ((current
                    (case kind
                      ((:completed :blocked :max-tokens :interrupted)
                       (assert-released-v0-keys reason '(:kind) nil label)
                       :unchanged)
                      (:aborted
                       (if (%member-present-p reason :reason)
                           :unchanged
                           (progn
                             (assert-released-v0-keys reason '(:kind) nil label)
                             (list :kind :aborted :reason (list :kind :legacy)))))
                      (:disposed
                       (assert-released-v0-keys reason '(:kind) nil label)
                       (list :kind :aborted :reason (list :kind :disposed)))
                      (:error
                       (if (%member-present-p reason :error)
                           :unchanged
                           (%normalize-v0-error-reason reason seq session-id)))
                      (t :unchanged))))
              (if (eq current :unchanged)
                  event
                  (let ((copy (copy-list event))
                        (data-copy (copy-list data)))
                    (setf (getf data-copy :reason) current)
                    (setf (getf copy :data) data-copy)
                    copy))))))))

(defun %normalize-v0-error-reason (reason seq session-id)
  "Convert one legacy error turn-end reason to `(:kind :error :error FAILURE)'."
  (session-format-count (getf reason :step) (format nil "turn/end ~a error step" seq))
  (let ((label (format nil "turn/end ~a reason" seq)))
    (if (%member-present-p reason :failure)
        (let* ((failure-label (format nil "turn/end ~a failure" seq))
               (record (released-v0-record (getf reason :failure) failure-label)))
          (assert-released-v0-keys reason '(:kind :step :failure) nil label)
          (assert-released-v0-keys record '(:message :code)
                                   '(:status :provider-retry-after-ms :request-id)
                                   failure-label)
          (unless (and (stringp (getf record :message)) (stringp (getf record :code)))
            (%malformed-legacy session-id :turn/end seq))
          (list :kind :error :error record))
        (progn
          (assert-released-v0-keys reason '(:kind :step :message) '(:code) label)
          (let ((message (getf reason :message))
                (code (getf reason :code)))
            (unless (and (stringp message)
                         (or (not (%member-present-p reason :code)) (stringp code)))
              (%malformed-legacy session-id :turn/end seq))
            (list :kind :error
                  :error (list :message message
                               :code (if (stringp code) code "UNKNOWN"))))))))

(defun %normalize-v0-request-header (event session-id)
  "Drop a legacy request-header `messagePrefix'."
  (if (not (eq (getf event :type) :request/header))
      event
      (let* ((seq (getf event :seq))
             (data (released-v0-record (getf event :data)
                                       (format nil "request/header ~a data" seq)))
             (header (released-v0-record (getf data :header)
                                         (format nil "request/header ~a header" seq))))
        (if (not (%member-present-p header :message-prefix))
            event
            (progn
              (unless (%array-p (getf header :message-prefix))
                (error 'session-format-error
                       :message (format nil "session ~a contains malformed request/header messagePrefix at seq ~a"
                                        (json-stringify session-id) seq)))
              (let ((current-header (copy-list header)))
                (remf current-header :message-prefix)
                (let ((copy (copy-list event))
                      (data-copy (copy-list data)))
                  (setf (getf data-copy :header) current-header)
                  (setf (getf copy :data) data-copy)
                  copy)))))))

(defun %normalize-v0-steering (event session-id)
  "Rename a retired `steering/message' to a user message."
  (if (not (eq (getf event :type) :steering/message))
      event
      (let* ((seq (getf event :seq))
             (label (format nil "steering/message ~a data" seq))
             (data (released-v0-record (getf event :data) label)))
        (if (%member-present-p data :message)
            (progn
              (assert-released-v0-keys data '(:turn :message) nil label)
              (session-format-count (getf data :turn)
                                    (format nil "steering/message ~a turn" seq))
              (let ((copy (copy-list event)))
                (setf (getf copy :type) :user/message)
                (setf (getf copy :data) (getf data :message))
                copy))
            (progn
              (assert-released-v0-keys data '(:turn :content :source) nil label)
              (session-format-count (getf data :turn)
                                    (format nil "steering/message ~a turn" seq))
              (let ((message (copy-list data)))
                (remf message :turn)
                (let ((copy (copy-list event)))
                  (setf (getf copy :type) :user/message)
                  (setf (getf copy :data)
                        (append message (list :id (%legacy-message-id session-id seq)
                                              :role :user)))
                  copy)))))))

(defun %normalize-v0-retry (event session-id retry-ids)
  "Give a legacy `llm/retry' the identity the current vocabulary requires."
  (if (not (eq (getf event :type) :llm/retry))
      event
      (let* ((seq (getf event :seq))
             (data (released-v0-record (getf event :data)
                                       (format nil "llm/retry ~a data" seq)))
             (chain (%retry-chain data))
             (retry-id (getf data :retry-id)))
        (cond
          ((and (stringp retry-id) (plusp (length retry-id)))
           (setf (gethash chain retry-ids) retry-id)
           event)
          ((%member-present-p data :retry-id) event)
          (t
           (let ((migrated (or (gethash chain retry-ids)
                               (format nil "legacy-retry:~a:~a" session-id seq))))
             (setf (gethash chain retry-ids) migrated)
             (let ((copy (copy-list event))
                   (data-copy (copy-list data)))
               (setf (getf data-copy :retry-id) migrated)
               (setf (getf copy :data) data-copy)
               copy)))))))

(defun %normalize-v0-compaction (event session-id state)
  "Track and complete the legacy compaction identity across a compaction run."
  (cond
    ((eq (getf event :type) :session/end-seed)
     (setf (getf state :compaction-id) nil)
     event)
    ((eq (getf event :type) :compaction/start)
     (let* ((seq (getf event :seq))
            (data (released-v0-record (getf event :data)
                                      (format nil "compaction/start ~a data" seq)))
            (existing (getf data :compaction-id)))
       (cond
         ((and (stringp existing) (plusp (length existing)))
          (setf (getf state :compaction-id) existing)
          event)
         ((%member-present-p data :compaction-id) event)
         (t
          (let ((id (format nil "legacy-compaction:~a:~a" session-id seq)))
            (setf (getf state :compaction-id) id)
            (let ((copy (copy-list event))
                  (data-copy (copy-list data)))
              (setf (getf data-copy :compaction-id) id)
              (setf (getf copy :data) data-copy)
              copy))))))
    (t
     (let ((compaction-id (getf state :compaction-id)))
       (cond
         ((null compaction-id) event)
         ((member (getf event :type) '(:compaction/summary :compaction/end) :test #'eq)
          (let ((normalized (%add-v0-compaction-id event compaction-id)))
            (when (eq (getf event :type) :compaction/end)
              (setf (getf state :compaction-id) nil))
            normalized))
         ((not (eq (getf event :type) :user/message)) event)
         (t
          (let* ((seq (getf event :seq))
                 (data (released-v0-record (getf event :data)
                                           (format nil "user/message ~a data" seq)))
                 (source (getf data :source)))
            (if (or (not (is-session-format-json-object source))
                    (not (eq (getf source :kind) :plugin))
                    (not (equal (getf source :plugin) "compact"))
                    (%member-present-p source :compaction-id))
                event
                (let ((source-copy (copy-list source))
                      (data-copy (copy-list data))
                      (copy (copy-list event)))
                  (setf (getf source-copy :compaction-id) compaction-id)
                  (setf (getf data-copy :source) source-copy)
                  (setf (getf copy :data) data-copy)
                  copy)))))))))

(defun %add-v0-compaction-id (event compaction-id)
  "Add the tracked compaction identity to one summary or end payload."
  (let* ((seq (getf event :seq))
         (data (released-v0-record (getf event :data)
                                   (format nil "~a ~a data" (%type-text (getf event :type)) seq))))
    (if (%member-present-p data :compaction-id)
        event
        (let ((copy (copy-list event))
              (data-copy (copy-list data)))
          (setf (getf data-copy :compaction-id) compaction-id)
          (setf (getf copy :data) data-copy)
          copy))))

(defun %normalize-v0-message (event session-id message-ids)
  "Promote the legacy message shapes to the current embedded-message ones."
  (let* ((seq (getf event :seq))
         (data (released-v0-record (getf event :data)
                                   (format nil "~a ~a data" (%type-text (getf event :type)) seq))))
    (case (getf event :type)
      (:user/message
       (if (or (%member-present-p data :id) (%member-present-p data :role)
               (%member-present-p data :message) (not (%member-present-p data :content))
               (not (%member-present-p data :source)))
           event
           (let ((data-copy (copy-list data))
                 (copy (copy-list event)))
             (setf (getf data-copy :id) (%legacy-message-id session-id seq))
             (setf (getf data-copy :role) :user)
             (setf (getf copy :data) data-copy)
             copy)))
      (:assistant/message
       (if (or (%member-present-p data :message)
               (not (%member-present-p data :content))
               (not (%member-present-p data +legacy-assistant-source-key+)))
           event
           (let* ((content (getf data :content))
                  (event-data (copy-list data))
                  (source (released-v0-record
                           (getf event-data +legacy-assistant-source-key+)
                           (format nil "assistant/message ~a legacy source" seq)))
                  (source-copy (copy-list source)))
             (remf event-data :content)
             (remf event-data +legacy-assistant-source-key+)
             (remf source-copy :kind)
             (let ((message (list :id (%legacy-message-id session-id seq)
                                  :role :assistant
                                  :content content
                                  :source (append source-copy (list :kind :model)))))
               (let ((copy (copy-list event)))
                 (setf (getf copy :data) (append event-data (list :message message)))
                 copy)))))
      (:tool/result
       (if (or (%member-present-p data :message)
               (not (%member-present-p data :call-id))
               (not (%member-present-p data :content))
               (not (%member-present-p data :is-error)))
           event
           (let ((call-id (getf data :call-id))
                 (content (getf data :content))
                 (is-error (getf data :is-error)))
             (if (or (not (stringp call-id))
                     (not (or (eq is-error t) (null is-error))))
                 event
                 (let ((event-data (copy-list data)))
                   (remf event-data :call-id)
                   (remf event-data :content)
                   (remf event-data :is-error)
                   (let* ((inherited (%replacement-start event))
                          (message-id (if (null inherited)
                                          (%legacy-message-id session-id seq)
                                          (gethash inherited message-ids))))
                     (when (null message-id)
                       (error 'session-format-error
                              :message (format nil "tool/result ~a replacement cites a message without identity"
                                               seq)))
                     (let ((message (list :id message-id
                                          :role :user
                                          :content (vector (list :type :tool-result
                                                                 :tool-call-id call-id
                                                                 :content content
                                                                 :is-error is-error))
                                          :source (list :kind :tool :call-id call-id))))
                       (let ((copy (copy-list event)))
                         (setf (getf copy :data) (append event-data (list :message message)))
                         copy))))))))
      (t event))))

(defun %object-field (record key)
  "KEY's value in one JSON object RECORD, or NIL for the empty object.

A JSON object is a plist here, except that `{}' is the keyword
EIKONAL.HARNESS.UTIL.JSON:+EMPTY-OBJECT+ rather than the empty plist, so the indexed read
must not walk it as one."
  (if (consp record) (getf record key) nil))

(defun %replacement-start (event)
  "The source sequence a replacement cites, or NIL when the event is not one."
  (let ((operation (getf event :surface-op)))
    (if (or (null operation)
            (not (is-session-format-json-object operation))
            (not (eq (getf operation :op) :replace)))
        nil
        (getf operation :start))))

(defun %v0-event-message-id (event)
  "The message identity one normalised event carries, or NIL."
  (let* ((seq (getf event :seq))
         (data (released-v0-record (getf event :data)
                                   (format nil "~a ~a data" (%type-text (getf event :type)) seq)))
         (message (if (eq (getf event :type) :user/message)
                      data
                      (let ((candidate (%object-field data :message)))
                        (and (is-session-format-json-object candidate) candidate)))))
    (let ((id (and message (getf message :id))))
      (and (stringp id) id))))

(defun %legacy-message-id (session-id seq)
  "The identity a legacy message without one is given."
  (format nil "legacy-message:~a:~a" session-id seq))

(defun %malformed-legacy (session-id type seq)
  "Refuse one malformed pre-react-loop event."
  (error 'session-format-error
         :message (format nil "session ~a contains malformed pre-react-loop ~a at seq ~a"
                          (json-stringify session-id) (%type-text type) seq)))

(defun %assert-source-delivery-marker (event input)
  "Refuse a current-generation delivery marker that names the wrong Session."
  (when (eq (getf event :type) :session-log-deepseek/delivery-accepted)
    (let* ((data (released-v0-record (getf event :data)
                                     (format nil "~a ~a data"
                                             (%type-text (getf event :type)) (getf event :seq))))
           (accepted (or (getf data :session-format-version) 0))
           (source-header (getf input :source-header))
           (inherited (and (%member-present-p source-header :parent-session)
                           (< (getf event :seq)
                              (session-format-count (getf input :source-inherited-event-count)
                                                    "format v0 inherited event count")))))
      (when (and (eql accepted 0)
                 (not inherited)
                 (not (equal (getf data :session-id) (getf source-header :id))))
        (error 'session-format-error
               :message "current-generation delivery marker names the wrong Session"))))
  nil)
