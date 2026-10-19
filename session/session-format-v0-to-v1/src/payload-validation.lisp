;;;; payload-validation.lisp --- nested released-v0 payload semantics
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/payload-validation.ts.
;;;;
;;;; The member inventory of `dispositions.lisp' says which members an event may
;;;; carry.  This file says what they have to mean: one function per event type
;;;; checks the nested shape of `data' down to every leaf, because the released
;;;; reader will hand these payloads to a current Session builder that assumes
;;;; them.  A payload this file admits is one every later generation can keep.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A tag is a keyword; a foreign payload value is a string
;;;;     Upstream every discriminant is a string, because a JavaScript type has
;;;;     one string kind.  Here the durable reader of this port interns the
;;;;     values `EIKONAL.HARNESS.CORE.SESSION' switches on — an event type, a content-block
;;;;     type, a stream-chunk type, a `kind', a `mode', an `operation', a
;;;;     `phase' — so those values are keywords and every `case' below matches
;;;;     one.  Two payloads are not this module's vocabulary and keep their
;;;;     strings: the recorded HTTP body of `web/deepseek-search-llm-request',
;;;;     which is replayed verbatim, and any discriminant the vocabulary does
;;;;     not enumerate, which a reader leaves as it read it.  That is why the
;;;;     `default' arms of the two closed switches below require a non-empty
;;;;     *string* rather than a name of any kind.
;;;;   A member is named as this log spells it
;;;;     A refusal names the member it is about, and this port's log spells a
;;;;     member exactly as EIKONAL.HARNESS.UTIL.JSON's writer does: the downcased symbol
;;;;     name.  So `member' renders as `member-name' where the original's
;;;;     camelCase renders as `memberName'.  The same rule already governs
;;;;     `%KEY-TEXT' in `validation-helpers.lisp'.
;;;;   A nullable member is null, and every such member is required
;;;;     JSON null is the symbol `NULL' here, so a member that is present and
;;;;     null is a value of its own rather than an absent one: `value === null'
;;;;     becomes `(EQ VALUE 'NULL)', and a member that is merely absent reads as
;;;;     NIL, which `%NULLABLE-VALUE' hands on to the member's own validator to
;;;;     refuse.  Every nullable member in this inventory is a required one, so
;;;;     absence has already been refused by `ASSERT-RELEASED-V0-KEYS' before
;;;;     the nullable check is reached and the two readings agree;
;;;;     `%NULLABLE-VALUE' says so at length.
;;;;   The two recorded texts are rebuilt with this port's writer
;;;;     A legacy goal message carries its payload as JSON inside the message
;;;;     text, and a title request frames its message list the same way.  Both
;;;;     are rebuilt here with EIKONAL.HARNESS.UTIL.JSON's writer.  That text is data a
;;;;     released harness wrote, so its member names are the wire's: the goal
;;;;     payload states `clearedAt', `roundsStarted', `createdAt', and
;;;;     `updatedAt', which are string keys here rather than this port's
;;;;     downcased symbols, because a symbol name cannot carry the camel case.
;;;;     The title request's members are `seq' and `text', single lower-case
;;;;     words where the keyword and the wire already agree.
;;;;   `-0' is not a separate refusal
;;;;     `Object.is(value, -0)' exists because `JSON.stringify(-0)' writes `0'.
;;;;     A Common Lisp reader has no `-0' literal to read, so the case cannot
;;;;     arise; the same reasoning EIKONAL.HARNESS.SESSION.SESSION-FORMAT's own
;;;;     `json.lisp' records for its version of this check.
;;;;   A kind the inventory does not enumerate may be a keyword
;;;;     The `default' arm of the message-source switch refuses a kind that is not
;;;;     a non-empty string, because every discriminant is a string upstream.  A
;;;;     source kind is one of the values this reader interns, and a later
;;;;     generation names kinds the released inventory never did — v2 adds
;;;;     `agent-message' — so the arm admits an interned keyword as well.  A plugin
;;;;     NAME is not a discriminant: `plugin' stays the string the log spells, and
;;;;     the compact plugin is matched on that string rather than on an `EQ' that no
;;;;     string could ever satisfy.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

;;; ---------------------------------------------------------------------------
;;; Labels
;;; ---------------------------------------------------------------------------

(defun %event-label (type seq)
  "TYPE and SEQ as the original's `` `${event.type} ${event.seq}' ''.
Downcased, because an event type is a keyword here and the log spells it in
lower case."
  (format nil "~(~a~) ~d" type seq))

(defun %sub-label (base suffix)
  "BASE with one member name appended, which is how every refusal here names its
subject."
  (format nil "~a ~a" base suffix))

(defun %member-name (key)
  "KEY as this port's log spells a member: the downcased symbol name."
  (if (symbolp key)
      (string-downcase (symbol-name key))
      (format nil "~a" key)))

(defun %literal-text (value)
  "VALUE as the original's `String(value)' renders one admitted member of a
literal set."
  (cond ((stringp value) value)
        ((eq value t) "true")
        ((symbolp value) (string-downcase (symbol-name value)))
        (t (format nil "~a" value))))

;;; ---------------------------------------------------------------------------
;;; The scalar and container admissions
;;; ---------------------------------------------------------------------------

(defun %exact-record (value label required &optional optional)
  "VALUE as one JSON object carrying exactly REQUIRED plus OPTIONAL.

See `ASSERT-RELEASED-V0-KEYS' for the two refusals and their order."
  (let ((record (released-v0-record value label)))
    (assert-released-v0-keys record required optional label)
    record))

(defun %array-p (value)
  "Whether VALUE is a JSON array here, which is a general vector.

A string is a vector in Common Lisp and an Array only in neither language, so
the element type is what separates the two: EIKONAL.HARNESS.UTIL.JSON reads an array as a
vector `T' and a string as a vector of characters."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %string-value (value label)
  "Require VALUE to be a JSON string, naming LABEL in the refusal."
  (unless (stringp value)
    (error 'session-format-error
           :message (format nil "~a must be a string" label)))
  nil)

(defun %non-empty-string (value label)
  "Require VALUE to be a non-empty JSON string, naming LABEL in the refusal."
  (unless (and (stringp value) (> (length value) 0))
    (error 'session-format-error
           :message (format nil "~a must be a non-empty string" label)))
  nil)

(defun %boolean-value (value label)
  "Require VALUE to be a JSON boolean, which is T or NIL here.

NIL is JSON false, so a caller whose member is optional must ask
`%MEMBER-PRESENT-P' first: an absent member reads as NIL too, and this test
cannot tell the two apart."
  (unless (or (eq value t) (null value))
    (error 'session-format-error
           :message (format nil "~a must be a boolean" label)))
  nil)

(defun %count-value (value label)
  "Require VALUE to be a count; see SESSION-FORMAT-COUNT."
  (session-format-count value label))

(defun %safe-integer-value (value label)
  "Require VALUE to be a safe integer; see SESSION-FORMAT-SAFE-INTEGER."
  (session-format-safe-integer value label))

(defun %positive-integer-value (value label)
  "Require VALUE to be a count above zero, and answer it."
  (let ((result (%count-value value label)))
    (when (zerop result)
      (error 'session-format-error
             :message (format nil "~a must be positive" label)))
    result))

(defun %finite-number-value (value label)
  "Require VALUE to be a finite JSON number, and answer it.

See the file header for the negative zero the original also refuses."
  (unless (or (integerp value)
              (and (floatp value)
                   (not (sb-ext:float-infinity-p value))
                   (not (sb-ext:float-nan-p value))))
    (error 'session-format-error
           :message (format nil "~a must be a finite number" label)))
  value)

(defun %literal-value (value allowed label)
  "Require VALUE to be one of ALLOWED, naming every admitted one in the refusal."
  (unless (member value allowed :test #'equal)
    (error 'session-format-error
           :message (format nil "~a must be one of ~{~a~^, ~}"
                            label (mapcar #'%literal-text allowed))))
  nil)

(defun %nullable-value (value label validate)
  "Validate VALUE unless it is null, which is what the original admits.

JSON null is the symbol `NULL' here, so the original's `value !== null' is the
identity test below.  A member that is absent reads as NIL and every nullable
member in this inventory is required, so absence has already been refused by
`ASSERT-RELEASED-V0-KEYS' before this is reached; a value that is absent anyway
reaches VALIDATE and is refused there."
  (unless (json-null-p value)
    (funcall validate value label))
  nil)

(defun %array-value (value label validate)
  "Require VALUE to be a JSON array and validate every member of it.

Each member is validated with its own label, `label[index]', which is how a
refusal points at the member rather than at the array.  The answer is VALUE."
  (unless (%array-p value)
    (error 'session-format-error
           :message (format nil "~a must be an array" label)))
  (loop for index from 0 below (length value)
        do (funcall validate (aref value index)
                    (format nil "~a[~d]" label index)))
  value)

;;; ---------------------------------------------------------------------------
;;; Coordinates, earlier references, and sequence lists
;;; ---------------------------------------------------------------------------

(defun %coordinate-pair (data label)
  "Require DATA to carry the turn and step coordinates every step-scoped event
has."
  (%count-value (getf data :turn) (%sub-label label "turn"))
  (%count-value (getf data :step) (%sub-label label "step"))
  nil)

(defun %earlier-seq (value event-seq label)
  "Require VALUE to be a safe integer naming an event before EVENT-SEQ."
  (let ((seq (%count-value value label)))
    (when (>= seq event-seq)
      (error 'session-format-error
             :message (format nil "~a must identify an earlier event" label)))
    seq))

(defun %seq-array (value event-seq label require-non-empty)
  "Require VALUE to be an array of distinct earlier sequence numbers.

The members must each name an event before EVENT-SEQ, and no two may repeat.
REQUIRE-NON-EMPTY refuses the empty array, which an event whose references must
exist always sets.  The answer is VALUE."
  (let ((seen (make-hash-table :test #'eql)))
    (let ((values (%array-value
                   value label
                   (lambda (member member-label)
                     (let ((seq (%earlier-seq member event-seq member-label)))
                       (when (gethash seq seen)
                         (error 'session-format-error
                                :message (format nil "~a repeats seq ~d" label seq)))
                       (setf (gethash seq seen) t))))))
      (when (and require-non-empty (zerop (length values)))
        (error 'session-format-error
               :message (format nil "~a must be non-empty" label)))
      values)))

;;; ---------------------------------------------------------------------------
;;; Usage, failures, and content
;;; ---------------------------------------------------------------------------

(defun %llm-failure-value (value label)
  "Validate one recorded provider failure."
  (let ((failure (%exact-record value label '(:message :code)
                                '(:status :provider-retry-after-ms :request-id))))
    (%non-empty-string (getf failure :message) (%sub-label label "message"))
    (%non-empty-string (getf failure :code) (%sub-label label "code"))
    (when (%member-present-p failure :status)
      (let ((status (%safe-integer-value (getf failure :status) (%sub-label label "status"))))
        (when (or (< status 100) (> status 599))
          (error 'session-format-error
                 :message (format nil "~a status must be 100 through 599" label)))))
    (when (%member-present-p failure :provider-retry-after-ms)
      (when (<= (%finite-number-value (getf failure :provider-retry-after-ms)
                                      (%sub-label label "providerRetryAfterMs"))
                0)
        (error 'session-format-error
               :message (format nil "~a providerRetryAfterMs must be positive" label))))
    (when (%member-present-p failure :request-id)
      (%non-empty-string (getf failure :request-id) (%sub-label label "requestId"))))
  nil)

(defun %token-usage-value (value label)
  "Validate one recorded token usage.

Every member the record actually carries is a count, not just the two the
inventory requires: a usage with a member this port does not know would
otherwise reach a current reader as an unchecked number."
  (let ((usage (%exact-record value label '(:input-tokens :output-tokens)
                              '(:total-tokens :cache-read-tokens
                                :cache-write-tokens :reasoning-tokens))))
    (loop for tail on usage by #'cddr
          for key = (car tail)
          do (%count-value (getf usage key) (%sub-label label (%member-name key)))))
  nil)

(defun %image-attachment-value (value label)
  "Validate one recorded image attachment."
  (let ((attachment (%exact-record value label
                                   '(:attachment-id :media-type :bytes :width :height)
                                   '(:name :original-dimensions))))
    (%non-empty-string (getf attachment :attachment-id) (%sub-label label "attachmentId"))
    (%literal-value (getf attachment :media-type)
                    '("image/png" "image/jpeg" "image/webp" "image/gif")
                    (%sub-label label "mediaType"))
    (%count-value (getf attachment :bytes) (%sub-label label "bytes"))
    (%positive-integer-value (getf attachment :width) (%sub-label label "width"))
    (%positive-integer-value (getf attachment :height) (%sub-label label "height"))
    (when (%member-present-p attachment :name)
      (%string-value (getf attachment :name) (%sub-label label "name")))
    (when (%member-present-p attachment :original-dimensions)
      (let ((dimensions (%exact-record (getf attachment :original-dimensions)
                                       (%sub-label label "originalDimensions")
                                       '(:width :height))))
        (%positive-integer-value (getf dimensions :width) (%sub-label label "original width"))
        (%positive-integer-value (getf dimensions :height) (%sub-label label "original height"))))
    nil))

(defun %content-blocks-value (value label version)
  "Validate an array of content blocks."
  (%array-value value label
                (lambda (member member-label)
                  (%content-block-value member member-label version)))
  nil)

(defun %content-block-value (value label version)
  "Validate one content block.

VERSION is admitted because a tool-result block nests further blocks and a
tool-call block's arguments are a string in every released generation; the
parameter keeps the two generations' readers one function."
  (let ((block (released-v0-record value label)))
    (case (getf block :type)
      ((:text :reasoning)
       (assert-released-v0-keys block '(:type :text) nil label)
       (%string-value (getf block :text) (%sub-label label "text")))
      (:image
       (assert-released-v0-keys block '(:type :attachment) nil label)
       (%image-attachment-value (getf block :attachment) (%sub-label label "attachment")))
      (:tool-call
       (assert-released-v0-keys block '(:type :id :name :arguments) nil label)
       (%non-empty-string (getf block :id) (%sub-label label "id"))
       (%non-empty-string (getf block :name) (%sub-label label "name"))
       (%string-value (getf block :arguments) (%sub-label label "arguments")))
      (:tool-result
       (assert-released-v0-keys block '(:type :tool-call-id :content) '(:is-error) label)
       (%non-empty-string (getf block :tool-call-id) (%sub-label label "toolCallId"))
       (%content-blocks-value (getf block :content) (%sub-label label "content") version)
       (when (%member-present-p block :is-error)
         (%boolean-value (getf block :is-error) (%sub-label label "isError"))))
      (t
       (%non-empty-string (getf block :type) (%sub-label label "type"))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Messages and their sources
;;; ---------------------------------------------------------------------------

(defun %message-value (value label version &optional expected)
  "Validate one recorded message.

EXPECTED, when given, is :USER, :ASSISTANT, or :TOOL: the role the citing event
has already decided the message must have, and the source kind that goes with
it.  NIL admits every released role and source."
  (let* ((message (%exact-record value label '(:id :role :content :source)))
         (source (released-v0-record (getf message :source) (%sub-label label "source"))))
    (%non-empty-string (getf message :id) (%sub-label label "id"))
    (case expected
      (:assistant (%literal-value (getf message :role) '(:assistant) (%sub-label label "role")))
      ((:user :tool) (%literal-value (getf message :role) '(:user) (%sub-label label "role")))
      (t (%literal-value (getf message :role) '(:system :user :assistant)
                         (%sub-label label "role"))))
    (%content-blocks-value (getf message :content) (%sub-label label "content") version)
    (if (and (< version 2)
             (eq expected :user)
             (eq (getf source :kind) :goal)
             (%member-present-p source :change))
        (%legacy-goal-message-value message source label)
        (%message-source-value source (%sub-label label "source") version expected))
    (when (eq expected :tool)
      (let* ((content (getf message :content))
             (block (if (and (%array-p content) (= (length content) 1))
                        (released-v0-record (aref content 0) (%sub-label label "tool result"))
                        nil)))
        (unless (and (eq (getf block :type) :tool-result)
                     (equal (getf block :tool-call-id) (getf source :call-id)))
          (error 'session-format-error
                 :message (format nil "~a must contain exactly one tool-result block" label)))))
    nil))

(defun %legacy-goal-message-value (message source label)
  "Validate one pre-v2 goal message against the change its source carries.

Such a message recorded the goal state as text because the older format had no
member for it, so the only way to know the text is right is to rebuild it from
the change the same message cites.  See the file header for the writer."
  (assert-released-v0-keys source '(:kind :goal-id :revision :round :change)
                           nil (%sub-label label "source"))
  (%non-empty-string (getf source :goal-id) (%sub-label label "source goalId"))
  (%positive-integer-value (getf source :revision) (%sub-label label "source revision"))
  (unless (eql (getf source :round) 0)
    (error 'session-format-error
           :message (format nil "~a legacy goal source round must be 0" label)))
  (let* ((change (released-v0-record (getf source :change) (%sub-label label "source change")))
         (clear-p (eq (getf change :operation) :clear)))
    (%goal-change-value change (%sub-label label "source change"))
    (let ((ref (released-v0-record (if clear-p
                                       (getf change :cleared)
                                       (getf change :goal))
                                   (%sub-label label "source change ref"))))
      (unless (and (equal (getf source :goal-id) (getf ref :id))
                   (equal (getf source :revision) (getf ref :revision)))
        (error 'session-format-error
               :message (format nil "~a legacy goal source does not match its change" label))))
    (let* ((payload (if clear-p
                        ;; The member names are the wire's, not this port's:
                        ;; the text is data the released harness wrote, and a
                        ;; symbol name cannot carry camel case, so these keys are
                        ;; strings.
                        (list "cleared" (getf change :cleared)
                              "clearedAt" (getf change :cleared-at))
                        (list "goal" (getf change :goal)
                              "roundsStarted" (getf change :rounds-started)
                              "createdAt" (getf change :created-at)
                              "updatedAt" (getf change :updated-at))))
           (expected (vector (list :type :text
                                   :text (format nil "<goal_state>~a</goal_state>"
                                                 (json-stringify payload))))))
      (unless (deep-equal-json (getf message :content) expected)
        (error 'session-format-error
               :message (format nil "~a legacy goal content does not match its change" label)))))
  nil)

(defun %message-source-value (value label version expected)
  "Validate one recorded message source.

EXPECTED, when given, fixes the kind before the kind's own shape is read, so a
tool result citing a model source is refused as that rather than as a malformed
model source."
  (let ((source (released-v0-record value label)))
    (when (and (eq expected :assistant) (not (eq (getf source :kind) :model)))
      (error 'session-format-error
             :message (format nil "~a must be model source" label)))
    (when (and (eq expected :tool) (not (eq (getf source :kind) :tool)))
      (error 'session-format-error
             :message (format nil "~a must be tool source" label)))
    (case (getf source :kind)
      (:user
       (assert-released-v0-keys source '(:kind) '(:rpc-id :client-time-zone) label)
       (when (%member-present-p source :rpc-id)
         (%non-empty-string (getf source :rpc-id) (%sub-label label "rpcId")))
       (when (%member-present-p source :client-time-zone)
         (%non-empty-string (getf source :client-time-zone) (%sub-label label "clientTimeZone"))))
      (:plugin
       (%plugin-source-value source label))
      (:model
       (assert-released-v0-keys source '(:kind :provider :model) '(:replay-state) label)
       (%non-empty-string (getf source :provider) (%sub-label label "provider"))
       (%non-empty-string (getf source :model) (%sub-label label "model")))
      (:tool
       (assert-released-v0-keys source '(:kind :call-id) nil label)
       (%non-empty-string (getf source :call-id) (%sub-label label "callId")))
      (:agent-instructions
       (assert-released-v0-keys source '(:kind :form :changes)
                                '(:baseline :baseline-identity) label)
       (%literal-value (getf source :form) '(:instructions) (%sub-label label "form"))
       (when (%member-present-p source :baseline)
         (%literal-value (getf source :baseline) (list t) (%sub-label label "baseline")))
       (when (%member-present-p source :baseline-identity)
         (%non-empty-string (getf source :baseline-identity) (%sub-label label "baselineIdentity")))
       (%array-value
        (getf source :changes) (%sub-label label "changes")
        (lambda (member member-label)
          (let ((change (%exact-record member member-label '(:action :scope :path) '(:digest))))
            (%literal-value (getf change :action) '(:set :replace :remove)
                            (%sub-label member-label "action"))
            (%string-value (getf change :scope) (%sub-label member-label "scope"))
            (%string-value (getf change :path) (%sub-label member-label "path"))
            (when (%member-present-p change :digest)
              (%string-value (getf change :digest) (%sub-label member-label "digest")))))))
      (:session-reference
       (%session-reference-source-value source label version))
      (:team-message
       (assert-released-v0-keys source '(:kind :team-id :message-id :sender-id :sender-name) nil label)
       (dolist (key '(:team-id :message-id :sender-id))
         (%non-empty-string (getf source key) (%sub-label label (%member-name key))))
       (%string-value (getf source :sender-name) (%sub-label label "senderName")))
      (:goal
       (assert-released-v0-keys source '(:kind :goal-id :revision :round) nil label)
       (%non-empty-string (getf source :goal-id) (%sub-label label "goalId"))
       (%positive-integer-value (getf source :revision) (%sub-label label "revision"))
       (%positive-integer-value (getf source :round) (%sub-label label "round")))
      (:skill-invocation
       (assert-released-v0-keys source '(:kind :name :form) nil label)
       (%non-empty-string (getf source :name) (%sub-label label "name"))
       (%literal-value (getf source :form) '(:instructions) (%sub-label label "form")))
      (:skill-catalog
       (assert-released-v0-keys source '(:kind :form :entries) '(:update) label)
       (%literal-value (getf source :form) '(:catalog) (%sub-label label "form"))
       (when (%member-present-p source :update)
         (%literal-value (getf source :update) (list t) (%sub-label label "update")))
       (%array-value
        (getf source :entries) (%sub-label label "entries")
        (lambda (member member-label)
          (let ((entry (%exact-record member member-label '(:name :description))))
            (%non-empty-string (getf entry :name) (%sub-label member-label "name"))
            (%string-value (getf entry :description) (%sub-label member-label "description"))))))
      ((:coordinator :subagent-report)
       (assert-released-v0-keys source '(:kind :form :sender-session-id) nil label)
       (%literal-value (getf source :form) '(:relay) (%sub-label label "form"))
       (%non-empty-string (getf source :sender-session-id) (%sub-label label "senderSessionId")))
      (:subagent-settled
       (assert-released-v0-keys source '(:kind :form :summary :sender-session-id) nil label)
       (%literal-value (getf source :form) '(:notice) (%sub-label label "form"))
       (%string-value (getf source :summary) (%sub-label label "summary"))
       (%non-empty-string (getf source :sender-session-id) (%sub-label label "senderSessionId")))
      (:webhook
       (assert-released-v0-keys source
                                '(:kind :provider :source :delivery-id :rule-id :form :summary)
                                nil label)
       (dolist (key '(:provider :source :delivery-id :rule-id))
         (%non-empty-string (getf source key) (%sub-label label (%member-name key))))
       (%literal-value (getf source :form) '(:notice) (%sub-label label "form"))
       (%string-value (getf source :summary) (%sub-label label "summary")))
      (t
       ;; A kind this inventory does not enumerate is a later generation's, which
       ;; the durable reader interns like the kinds it does enumerate, or a name it
       ;; left as the string it read.  The original admits any non-empty string
       ;; kind, so both spellings are admitted here.
       (let ((kind (getf source :kind)))
         (unless (or (keywordp kind)
                     (and (stringp kind) (plusp (length kind))))
           (error 'session-format-error
                  :message (format nil "~a kind must be a non-empty string" label))))))
    nil))

(defun %plugin-source-value (source label)
  "Validate one plugin message source.

The compact plugin's two identifiers are required and the rest of the source is
shaped by whichever form it declares, so the form decides what else is read."
  (let ((optional (list :form :sections :summary))
        ;; `plugin' is a plugin name rather than a discriminant this reader
        ;; interns, so the compact plugin is the string the log spells.
        (plugin (getf source :plugin)))
    (when (equal plugin "compact")
      (setf optional (append optional (list :compaction-id :source-command-id))))
    (assert-released-v0-keys source '(:kind :plugin) optional label)
    (%non-empty-string plugin (%sub-label label "plugin"))
    (when (equal plugin "compact")
      (%non-empty-string (getf source :compaction-id) (%sub-label label "compactionId"))
      (when (%member-present-p source :source-command-id)
        (%non-empty-string (getf source :source-command-id) (%sub-label label "sourceCommandId"))))
    ;; Presence, not truth: a stated `"form": false' must reach the vocabulary
    ;; check below, where the original refuses it.
    (unless (%member-present-p source :form)
      (return-from %plugin-source-value nil))
    (let ((form (getf source :form)))
      (%literal-value form '(:instructions :catalog :snapshot :notice :relay :recall)
                      (%sub-label label "form"))
      (cond
        ((eq form :snapshot)
         (%array-value
          (getf source :sections) (%sub-label label "sections")
          (lambda (member member-label)
            (let ((section (%exact-record member member-label '(:name :text))))
              (%non-empty-string (getf section :name) (%sub-label member-label "name"))
              (%string-value (getf section :text) (%sub-label member-label "text"))))))
        ((%member-present-p source :sections)
         (error 'session-format-error
                :message (format nil "~a sections require snapshot form" label))))
      (cond
        ((eq form :notice)
         (%string-value (getf source :summary) (%sub-label label "summary")))
        ((%member-present-p source :summary)
         (error 'session-format-error
                :message (format nil "~a summary requires notice form" label))))
      nil)))

(defun %session-reference-source-value (source label version)
  "Validate one session-reference source and the references it cites.

Every reference must account for the messages it captured: the retained and
omitted counts have to add up, `truncated' has to agree with whether anything
was left out, and the declared input positions have to be the reference's own.
The list is otherwise a capture of another Session's log, which this format
stores without reinterpreting."
  (assert-released-v0-keys source '(:kind :form :version :references) nil label)
  (%literal-value (getf source :form) '(:recall) (%sub-label label "form"))
  (%literal-value (getf source :version) (list 1) (%sub-label label "version"))
  (let ((expected-input-index 0)
        (session-ids (make-hash-table :test #'equal)))
    (let ((references
            (%array-value
             (getf source :references) (%sub-label label "references")
             (lambda (member member-label)
               (let ((reference
                      (%exact-record
                       member member-label
                       '(:session-id :label :captured-through-seq :compacted
                         :original-messages :retained-messages :omitted-messages
                         :omitted-bytes :truncated :input-index)
                       (when (>= version 1) '(:captured-format-version)))))
                 (%non-empty-string (getf reference :session-id)
                                    (%sub-label member-label "sessionId"))
                 (%string-value (getf reference :label) (%sub-label member-label "label"))
                 (unless (json-null-p (getf reference :captured-through-seq))
                   (%count-value (getf reference :captured-through-seq)
                                 (%sub-label member-label "capturedThroughSeq")))
                 (when (%member-present-p reference :captured-format-version)
                   (let ((captured (%count-value (getf reference :captured-format-version)
                                                 (%sub-label member-label "capturedFormatVersion"))))
                     (when (or (< captured 1) (> captured version))
                       (error 'session-format-error
                              :message (format nil "~a capturedFormatVersion must be between 1 and ~d"
                                               member-label version)))))
                 (%boolean-value (getf reference :compacted)
                                 (%sub-label member-label "compacted"))
                 (let ((original (%count-value (getf reference :original-messages)
                                               (%sub-label member-label "originalMessages")))
                       (retained (%count-value (getf reference :retained-messages)
                                               (%sub-label member-label "retainedMessages")))
                       (omitted (%count-value (getf reference :omitted-messages)
                                              (%sub-label member-label "omittedMessages")))
                       (omitted-bytes (%count-value (getf reference :omitted-bytes)
                                                    (%sub-label member-label "omittedBytes")))
                       (input-index (%count-value (getf reference :input-index)
                                                  (%sub-label member-label "inputIndex")))
                       (truncated (getf reference :truncated)))
                   (%boolean-value truncated (%sub-label member-label "truncated"))
                   (when (or (> retained original) (/= omitted (- original retained)))
                     (error 'session-format-error
                            :message (format nil "~a message counts are inconsistent" member-label)))
                   (unless (eql truncated (or (> omitted 0) (> omitted-bytes 0)))
                     (error 'session-format-error
                            :message (format nil "~a truncated disagrees with omitted content"
                                             member-label)))
                   (unless (= input-index expected-input-index)
                     (error 'session-format-error
                            :message (format nil "~a inputIndex must match reference position"
                                             label)))
                   (incf expected-input-index))
                 (let ((session-id (getf reference :session-id)))
                   (when (gethash session-id session-ids)
                     (error 'session-format-error
                            :message (format nil "~a repeats sessionId ~a" label session-id)))
                   (setf (gethash session-id session-ids) t)))))))
      (when (zerop (length references))
        (error 'session-format-error
               :message (format nil "~a references must be non-empty" label))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Stream chunks and finish reasons
;;; ---------------------------------------------------------------------------

(defun %stream-chunk-value (value label)
  "Validate one recorded assistant stream chunk."
  (let ((chunk (released-v0-record value label)))
    (case (getf chunk :type)
      (:block-start
       (assert-released-v0-keys chunk '(:type :index :block-type) nil label)
       (%count-value (getf chunk :index) (%sub-label label "index"))
       (%non-empty-string (getf chunk :block-type) (%sub-label label "blockType")))
      ((:text-delta :reasoning-delta)
       (assert-released-v0-keys chunk '(:type :index :text) nil label)
       (%count-value (getf chunk :index) (%sub-label label "index"))
       (%string-value (getf chunk :text) (%sub-label label "text")))
      (:tool-call-delta
       (assert-released-v0-keys chunk '(:type :index :id :arguments-delta) '(:name) label)
       (%count-value (getf chunk :index) (%sub-label label "index"))
       (%non-empty-string (getf chunk :id) (%sub-label label "id"))
       (when (%member-present-p chunk :name)
         (%string-value (getf chunk :name) (%sub-label label "name")))
       (%string-value (getf chunk :arguments-delta) (%sub-label label "argumentsDelta")))
      (:block-end
       (assert-released-v0-keys chunk '(:type :index :block) nil label)
       (%count-value (getf chunk :index) (%sub-label label "index"))
       (%content-block-value (getf chunk :block) (%sub-label label "block") 1))
      (:usage
       (assert-released-v0-keys chunk '(:type :usage) nil label)
       (%token-usage-value (getf chunk :usage) (%sub-label label "usage")))
      (:finish
       (assert-released-v0-keys chunk '(:type :reason) '(:replay-state) label)
       (%finish-reason-value (getf chunk :reason) (%sub-label label "reason"))
       (when (%member-present-p chunk :replay-state)
         (%replay-envelope-value (getf chunk :replay-state) (%sub-label label "replayState"))))
      (t
       (error 'session-format-error
              :message (format nil "~a has unknown stream chunk type ~a"
                               label (%key-text (getf chunk :type))))))
    nil))

(defun %finish-reason-value (value label)
  "Validate one provider finish reason.

An enumerated kind carries the members its shape requires and nothing else, and
is done: the original leaves each branch early with `return', so the non-empty
kind test below is reached only by a kind the vocabulary does not name — which
this port's reader hands on as the string it read."
  (let* ((reason (released-v0-record value label))
         (kind (getf reason :kind)))
    (when (or (eq kind :aborted) (eq kind :error))
      (assert-released-v0-keys reason '(:kind :failure) nil label)
      (%llm-failure-value (getf reason :failure) (%sub-label label "failure"))
      (return-from %finish-reason-value nil))
    (when (member kind '(:stop :tool-calls :max-tokens) :test #'eq)
      (assert-released-v0-keys reason '(:kind) nil label)
      (return-from %finish-reason-value nil))
    (%non-empty-string kind (%sub-label label "kind"))
    nil))

(defun %replay-envelope-value (value label)
  "Validate one recorded replay envelope.

The response is owner-opaque and only its presence is required here; the blocks
are admitted in either spelling of empty, so only a present non-array is
refused."
  (let ((replay (%exact-record value label '(:response) '(:blocks))))
    (when (and (%member-present-p replay :blocks)
               (not (%array-p (getf replay :blocks))))
      (error 'session-format-error
             :message (format nil "~a blocks must be an array" label)))
    nil))

(defun %turn-end-reason-value (value label)
  "Validate why one turn ended."
  (let ((reason (released-v0-record value label)))
    (case (getf reason :kind)
      ((:completed :blocked :max-tokens :interrupted)
       (assert-released-v0-keys reason '(:kind) nil label))
      (:aborted
       (assert-released-v0-keys reason '(:kind :reason) nil label)
       (let ((cause (released-v0-record (getf reason :reason) (%sub-label label "abort cause"))))
         (if (eq (getf cause :kind) :hook)
             (progn
               (assert-released-v0-keys cause '(:kind :reason) nil (%sub-label label "abort cause"))
               (%string-value (getf cause :reason) (%sub-label label "abort reason")))
             (progn
               (assert-released-v0-keys cause '(:kind) nil (%sub-label label "abort cause"))
               (%literal-value (getf cause :kind) '(:user :parent :disposed :legacy)
                               (%sub-label label "abort kind"))))))
      (:error
       (assert-released-v0-keys reason '(:kind :error) nil label)
       (%llm-failure-value (getf reason :error) (%sub-label label "error")))
      (t
       (%non-empty-string (getf reason :kind) (%sub-label label "kind"))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Request headers
;;; ---------------------------------------------------------------------------

(defun %request-header-value (value label)
  "Validate one recorded provider request header.

The adapter-default markers say which configuration members the adapter itself
filled rather than the user, so a marker naming a member the configuration does
not carry is refused: it would claim the adapter supplied nothing."
  (let* ((header (%exact-record value label '(:config)
                                '(:adapter-defaults :system :tools)))
         (config (%exact-record (getf header :config) (%sub-label label "config")
                                '(:provider :model)
                                '(:reasoning-effort :temperature :max-tokens :stop))))
    (%non-empty-string (getf config :provider) (%sub-label label "provider"))
    (%non-empty-string (getf config :model) (%sub-label label "model"))
    (when (%member-present-p config :reasoning-effort)
      (%non-empty-string (getf config :reasoning-effort) (%sub-label label "reasoningEffort")))
    (when (%member-present-p config :temperature)
      (%finite-number-value (getf config :temperature) (%sub-label label "temperature")))
    (when (%member-present-p config :max-tokens)
      (%positive-integer-value (getf config :max-tokens) (%sub-label label "maxTokens")))
    (when (%member-present-p config :stop)
      (%array-value (getf config :stop) (%sub-label label "stop") #'%string-value))
    (when (%member-present-p header :adapter-defaults)
      (let ((defaults (%exact-record (getf header :adapter-defaults)
                                     (%sub-label label "adapterDefaults")
                                     nil '(:reasoning-effort :max-tokens))))
        (loop for tail on defaults by #'cddr
              for key = (car tail)
              do (%literal-value (getf defaults key) (list t)
                                 (%sub-label (%sub-label label "adapterDefaults")
                                             (%member-name key)))
                 (unless (%member-present-p config key)
                   (error 'session-format-error
                          :message (format nil "~a adapter default ~a lacks config value"
                                           label (%member-name key)))))))
    (when (%member-present-p header :system)
      (%string-value (getf header :system) (%sub-label label "system")))
    (when (%member-present-p header :tools)
      (%array-value (getf header :tools) (%sub-label label "tools") #'%tool-schema-value))
    nil))

(defun %tool-schema-value (value label)
  "Validate one recorded tool schema.

The parameters are the tool's own JSON schema and stay opaque: this format
stores and returns them without interpreting a keyword or a `$ref'."
  (let ((schema (%exact-record value label '(:name :description :parameters))))
    (%non-empty-string (getf schema :name) (%sub-label label "name"))
    (%string-value (getf schema :description) (%sub-label label "description"))
    (released-v0-record (getf schema :parameters) (%sub-label label "parameters")))
  nil)

;;; ---------------------------------------------------------------------------
;;; Shadowed spans, goals, and schedules
;;; ---------------------------------------------------------------------------

(defun %shadowed-value (data event-seq label)
  "Validate the span one compaction event shadows.

The range and the sequence list have to name the same span: the range is what a
projection reads and the list is what the surface walk reads, and a log whose
two disagree would compact differently depending on who read it."
  (let* ((range (%exact-record (getf data :shadowed-range)
                               (%sub-label label "shadowedRange") '(:start :end)))
         (start (%earlier-seq (getf range :start) event-seq
                              (%sub-label label "shadowedRange start")))
         (end (%earlier-seq (getf range :end) event-seq
                            (%sub-label label "shadowedRange end")))
         (seqs (%seq-array (getf data :shadowed-seqs) event-seq
                           (%sub-label label "shadowedSeqs") t)))
    (unless (and (eql (aref seqs 0) start)
                 (eql (aref seqs (1- (length seqs))) end))
      (error 'session-format-error
             :message (format nil "~a shadowedRange must match shadowedSeqs endpoints" label)))
    (%count-value (getf data :shadowed-token-count)
                  (%sub-label label "shadowedTokenCount")))
  nil)

(defun %goal-ref-value (value label)
  "Validate one goal reference."
  (let ((ref (%exact-record value label '(:id :revision))))
    (%non-empty-string (getf ref :id) (%sub-label label "id"))
    (%positive-integer-value (getf ref :revision) (%sub-label label "revision")))
  nil)

(defun %goal-snapshot-value (value label)
  "Validate one goal snapshot.

A blocked goal carries the reason it is blocked; a goal in any other phase
carries none, so the two are refused in opposite directions rather than one
being ignored."
  (let ((goal (%exact-record value label
                             '(:id :revision :objective :phase :max-goal-rounds)
                             '(:blocked-reason))))
    (%non-empty-string (getf goal :id) (%sub-label label "id"))
    (%positive-integer-value (getf goal :revision) (%sub-label label "revision"))
    (%non-empty-string (getf goal :objective) (%sub-label label "objective"))
    (%literal-value (getf goal :phase) '(:active :paused :blocked :complete)
                    (%sub-label label "phase"))
    (%positive-integer-value (getf goal :max-goal-rounds)
                             (%sub-label label "maxGoalRounds"))
    (if (eq (getf goal :phase) :blocked)
        (let ((reason (%exact-record (getf goal :blocked-reason)
                                     (%sub-label label "blockedReason") '(:code :message))))
          (%non-empty-string (getf reason :code) (%sub-label label "blocked code"))
          (%non-empty-string (getf reason :message) (%sub-label label "blocked message")))
        (when (%member-present-p goal :blocked-reason)
          (error 'session-format-error
                 :message (format nil "~a blockedReason requires blocked phase" label)))))
  nil)

(defun %goal-change-value (data label)
  "Validate one recorded goal change.

A clear operation cites the goal it removed and no snapshot, because there is no
current state left to describe; every other operation cites the snapshot it
produced."
  (%literal-value (getf data :kind) '(:goal/change) (%sub-label label "kind"))
  (%literal-value (getf data :version) (list 1) (%sub-label label "version"))
  (if (eq (getf data :operation) :clear)
      (progn
        (assert-released-v0-keys data '(:kind :version :operation :cleared :cleared-at)
                                 nil (%sub-label label "data"))
        (%goal-ref-value (getf data :cleared) (%sub-label label "cleared"))
        (%count-value (getf data :cleared-at) (%sub-label label "clearedAt")))
      (progn
        (assert-released-v0-keys
         data
         '(:kind :version :operation :goal :rounds-started :created-at :updated-at)
         nil (%sub-label label "data"))
        (%literal-value (getf data :operation)
                        '(:create :edit :pause :resume :complete :block)
                        (%sub-label label "operation"))
        (%goal-snapshot-value (getf data :goal) (%sub-label label "goal"))
        (%count-value (getf data :rounds-started) (%sub-label label "roundsStarted"))
        (%count-value (getf data :created-at) (%sub-label label "createdAt"))
        (%count-value (getf data :updated-at) (%sub-label label "updatedAt"))))
  nil)

(defun %schedule-id-value (value label)
  "Validate one schedule identifier.

An identifier is compared and used as a key, so surrounding whitespace would
give one schedule two identities; only the exact spelling is admitted."
  (%non-empty-string value label)
  (unless (string= (string-trim '(#\Space #\Tab #\Newline #\Return #\Page #\Vt) value)
                   value)
    (error 'session-format-error
           :message (format nil "~a must not have surrounding whitespace" label)))
  nil)

(defun %instant-value (value label)
  "Validate one canonical UTC instant.

A timestamp is written in exactly one spelling here — four-digit year, three
fractional digits, `Z' — because every reader sorts and compares these as text
as well as time, and a second spelling of the same moment would sort
differently.  Calendar validity is checked too, which is what the original gets
from parsing and re-formatting the value."
  (unless (%canonical-utc-instant-p value)
    (error 'session-format-error
           :message (format nil "~a must be a canonical UTC instant" label)))
  nil)

(defun %days-in-month (year month)
  "How many days MONTH has in YEAR, by the Gregorian rule.

JavaScript's `Date' uses the Gregorian calendar for every year, including the
proleptic ones a four-digit timestamp can name, so the leap rule has no
exception here."
  (let ((leap (and (zerop (mod year 4))
                   (or (not (zerop (mod year 100)))
                       (zerop (mod year 400))))))
    (case month
      ((1 3 5 7 8 10 12) 31)
      ((4 6 9 11) 30)
      (2 (if leap 29 28))
      (t 0))))

(defun %canonical-utc-instant-p (value)
  "Whether VALUE is the one spelling of a real UTC instant this port admits.

The shape is ``YYYY-MM-DDTHH:MM:SS.mmmZ'' with a year other than zero, the date
has to exist, and the time has to be within a real day.  The original checks the
same three things by matching a pattern, parsing, and re-formatting; a reader
here has no `Date', so the calendar arithmetic is done directly."
  (and (stringp value)
       (= (length value) 24)
       (loop for index from 0 below 24
             for character = (char value index)
             always (case index
                      ((4 7) (char= character #\-))
                      (10 (char= character #\T))
                      ((13 16) (char= character #\:))
                      (19 (char= character #\.))
                      (23 (char= character #\Z))
                      (t (digit-char-p character))))
       (let* ((year (parse-integer value :start 0 :end 4))
              (month (parse-integer value :start 5 :end 7))
              (day (parse-integer value :start 8 :end 10))
              (hour (parse-integer value :start 11 :end 13))
              (minute (parse-integer value :start 14 :end 16))
              (second (parse-integer value :start 17 :end 19)))
         (and (> year 0)
              (<= 1 month 12)
              (<= 1 day (%days-in-month year month))
              (<= 0 hour 23)
              (<= 0 minute 59)
              (<= 0 second 59)))))

(defun %schedule-record-value (value label)
  "Validate one recorded schedule.

The recurring kind's period is bounded below because a schedule tighter than the
coordinator's own polling interval would fire in bursts rather than at the
interval the user asked for."
  (let ((record (released-v0-record value label)))
    (case (getf record :kind)
      (:after
       (assert-released-v0-keys record
                                '(:id :kind :prompt :after-seconds :scheduled-at) nil label)
       (%positive-integer-value (getf record :after-seconds) (%sub-label label "afterSeconds")))
      (:at
       (assert-released-v0-keys record '(:id :kind :prompt :scheduled-at) nil label))
      (:every
       (assert-released-v0-keys record
                                '(:id :kind :prompt :every-seconds :scheduled-at) nil label)
       (let ((seconds (%positive-integer-value (getf record :every-seconds)
                                               (%sub-label label "everySeconds"))))
         (when (< seconds 300)
           (error 'session-format-error
                  :message (format nil "~a everySeconds must be at least 300" label)))))
      (t
       (error 'session-format-error
              :message (format nil "~a has unknown schedule kind" label))))
    (%schedule-id-value (getf record :id) (%sub-label label "id"))
    (%non-empty-string (getf record :prompt) (%sub-label label "prompt"))
    (%instant-value (getf record :scheduled-at) (%sub-label label "scheduledAt")))
  nil)

(defun %schedule-change-value (data label)
  "Validate one recorded schedule change.

A dispatch is the coordinator's own record of an accepted firing, so it carries
the instant it was accepted; a delete and a create carry none."
  (%literal-value (getf data :version) (list 1) (%sub-label label "version"))
  (if (eq (getf data :operation) :create)
      (progn
        (assert-released-v0-keys data '(:version :operation :schedule)
                                 nil (%sub-label label "data"))
        (%schedule-record-value (getf data :schedule) (%sub-label label "schedule")))
      (progn
        (assert-released-v0-keys data '(:version :operation :id)
                                 (when (eq (getf data :operation) :dispatch)
                                   '(:accepted-at))
                                 (%sub-label label "data"))
        (%literal-value (getf data :operation) '(:delete :dispatch)
                        (%sub-label label "operation"))
        (%schedule-id-value (getf data :id) (%sub-label label "id"))
        (when (%member-present-p data :accepted-at)
          (%instant-value (getf data :accepted-at) (%sub-label label "acceptedAt")))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Titles, routes, subagents, and teams
;;; ---------------------------------------------------------------------------

(defun %model-route-value (value label)
  "Validate one provider and model pair."
  (let ((route (%exact-record value label '(:provider :model))))
    (%non-empty-string (getf route :provider) (%sub-label label "provider"))
    (%non-empty-string (getf route :model) (%sub-label label "model")))
  nil)

(defun %title-source-value (value label)
  "Validate where one session title came from.

A provider title may name the route that wrote it, because a title request is
its own model call; a fallback or user title has no route to name."
  (let ((source (released-v0-record value label)))
    (if (eq (getf source :kind) :provider)
        (progn
          (assert-released-v0-keys source '(:kind :provider) '(:model) label)
          (%non-empty-string (getf source :provider) (%sub-label label "provider"))
          (when (%member-present-p source :model)
            (%model-route-value (getf source :model) (%sub-label label "model"))))
        (progn
          (assert-released-v0-keys source '(:kind) nil label)
          (%literal-value (getf source :kind) '(:fallback :user) (%sub-label label "kind"))))
    nil))

(defun %subagent-descriptor-value (data label)
  "Validate one subagent descriptor.

A one-shot child is described by its provider alone.  A continuable child names
the agent route it was given, and the provider and model of that route have to
arrive together: one without the other would leave the child with a route it
cannot use."
  (%literal-value (getf data :version) (list 3) (%sub-label label "version"))
  (%non-empty-string (getf data :provider) (%sub-label label "provider"))
  (if (eq (getf data :mode) :one-shot)
      (progn
        (assert-released-v0-keys data '(:mode :version :provider) '(:label)
                                 (%sub-label label "data"))
        (when (%member-present-p data :label)
          (%string-value (getf data :label) (%sub-label label "label")))
        (return-from %subagent-descriptor-value nil)))
  (%literal-value (getf data :mode) '(:continuable) (%sub-label label "mode"))
  (%non-empty-string (getf data :label) (%sub-label label "label"))
  (dolist (key '(:agent-provider :agent-model :agent-reasoning-effort :persona))
    (when (%member-present-p data key)
      (%non-empty-string (getf data key) (%sub-label label (%member-name key)))))
  (unless (eq (%member-present-p data :agent-provider)
              (%member-present-p data :agent-model))
    (error 'session-format-error
           :message (format nil "~a agentProvider and agentModel must be paired" label)))
  (when (%member-present-p data :tool-filter)
    (let ((filter (%exact-record (getf data :tool-filter) (%sub-label label "toolFilter")
                                 nil '(:allow :deny))))
      (unless (or (%member-present-p filter :allow) (%member-present-p filter :deny))
        (error 'session-format-error
               :message (format nil "~a toolFilter requires allow or deny" label)))
      (when (%member-present-p filter :allow)
        (%array-value (getf filter :allow) (%sub-label label "allow") #'%non-empty-string))
      (when (%member-present-p filter :deny)
        (%array-value (getf filter :deny) (%sub-label label "deny") #'%non-empty-string))))
  nil)

(defun %allowed-models-value (value label)
  "Validate the model routes a subagent may be given.

Two routes naming the same provider and model are one route, so a repeat is
refused: a list that grows by repetition would make the selection policy's
answer depend on how many times a user asked for the same thing."
  (let ((seen (make-hash-table :test #'equal)))
    (let ((routes
            (%array-value
             value label
             (lambda (member member-label)
               (let ((route (%exact-record member member-label '(:provider :model))))
                 (%non-empty-string (getf route :provider) (%sub-label member-label "provider"))
                 (%non-empty-string (getf route :model) (%sub-label member-label "model"))
                 (let ((key (format nil "~a~c~a"
                                    (getf route :provider) #\Nul (getf route :model))))
                   (when (gethash key seen)
                     (error 'session-format-error
                            :message (format nil "~a repeats route ~a" label key)))
                   (setf (gethash key seen) t)))))))
      (when (zerop (length routes))
        (error 'session-format-error
               :message (format nil "~a must be non-empty" label))))
    nil))

(defun %team-selector (data label)
  "Validate the team a team event belongs to."
  (%literal-value (getf data :version) (list 1) (%sub-label label "version"))
  (%non-empty-string (getf data :team-id) (%sub-label label "teamId"))
  nil)

(defun %team-member-value (value label)
  "Validate one recorded team member."
  (let ((member (%exact-record value label
                               '(:id :name :description :provider :context :phase)
                               '(:error))))
    (%non-empty-string (getf member :id) (%sub-label label "id"))
    (%string-value (getf member :name) (%sub-label label "name"))
    (%string-value (getf member :description) (%sub-label label "description"))
    (%string-value (getf member :provider) (%sub-label label "provider"))
    (%literal-value (getf member :context) '(:fresh :fork) (%sub-label label "context"))
    (%literal-value (getf member :phase) '(:provisioning :active :failed)
                    (%sub-label label "phase"))
    (when (%member-present-p member :error)
      (%string-value (getf member :error) (%sub-label label "error"))))
  nil)

(defun %team-task-value (value label)
  "Validate one recorded team task."
  (let ((task (%exact-record value label
                             '(:id :revision :subject :description :status
                               :blocked-by :write-scopes)
                             '(:owner-id))))
    (%non-empty-string (getf task :id) (%sub-label label "id"))
    (%positive-integer-value (getf task :revision) (%sub-label label "revision"))
    (%string-value (getf task :subject) (%sub-label label "subject"))
    (%string-value (getf task :description) (%sub-label label "description"))
    (%literal-value (getf task :status) '(:pending :in-progress :completed :deleted)
                    (%sub-label label "status"))
    (when (%member-present-p task :owner-id)
      (%non-empty-string (getf task :owner-id) (%sub-label label "ownerId")))
    (%array-value (getf task :blocked-by) (%sub-label label "blockedBy") #'%non-empty-string)
    (%array-value (getf task :write-scopes) (%sub-label label "writeScopes") #'%string-value))
  nil)

(defun %team-message-value (value label version)
  "Validate one queued team message."
  (let ((message (%exact-record value label
                                '(:id :sender-id :sender-name :target-id
                                  :delivery :content))))
    (dolist (key '(:id :sender-id :target-id))
      (%non-empty-string (getf message key) (%sub-label label (%member-name key))))
    (%string-value (getf message :sender-name) (%sub-label label "senderName"))
    (%literal-value (getf message :delivery) '(:quiet :wakeup) (%sub-label label "delivery"))
    (%content-blocks-value (getf message :content) (%sub-label label "content") version))
  nil)

(defun %workflow-identity (data label)
  "Validate the run identity a tool-workflow event carries."
  (%non-empty-string (getf data :run-id) (%sub-label label "runId"))
  (%positive-integer-value (getf data :seq) (%sub-label label "seq"))
  nil)

;;; ---------------------------------------------------------------------------
;;; The recorded web-search request body
;;; ---------------------------------------------------------------------------

(defun %deep-seek-search-body-value (value label)
  "Validate the HTTP body one recorded web-search request carries.

This body is a provider request, not an event payload: it is replayed to the
service exactly as recorded, so its members keep the spellings the service
defines rather than this port's.  The body is admitted whole or not at all,
because a partially understood request is one the harness must not replay."
  (let* ((body (%exact-record value label '(:model :max_tokens :messages :tools)))
         (messages
           (%array-value
            (getf body :messages) (%sub-label label "messages")
            (lambda (member member-label)
              (let ((message (%exact-record member member-label '(:role :content))))
                (%literal-value (getf message :role) '("user")
                                (%sub-label member-label "role"))
                (let ((content
                        (%array-value
                         (getf message :content) (%sub-label member-label "content")
                         (lambda (block block-label)
                           (let ((text (%exact-record block block-label '(:type :text))))
                             (%literal-value (getf text :type) '("text")
                                             (%sub-label block-label "type"))
                             (%string-value (getf text :text)
                                            (%sub-label block-label "text")))))))
                  (unless (= (length content) 1)
                    (error 'session-format-error
                           :message (format nil "~a content must contain one text block"
                                            member-label))))))))
         (tools
           (%array-value
            (getf body :tools) (%sub-label label "tools")
            (lambda (member member-label)
              (let ((tool (%exact-record member member-label '(:type :name :max_uses))))
                (%literal-value (getf tool :type) '("web_search_20250305")
                                (%sub-label member-label "type"))
                (%literal-value (getf tool :name) '("web_search")
                                (%sub-label member-label "name"))
                (%positive-integer-value (getf tool :max_uses)
                                         (%sub-label member-label "max_uses")))))))
    (%non-empty-string (getf body :model) (%sub-label label "model"))
    (%positive-integer-value (getf body :max_tokens) (%sub-label label "max_tokens"))
    (unless (= (length messages) 1)
      (error 'session-format-error
             :message (format nil "~a messages must contain one user message" label)))
    (unless (= (length tools) 1)
      (error 'session-format-error
             :message (format nil "~a tools must contain one web search tool" label)))
    nil))

;;; ---------------------------------------------------------------------------
;;; The event dispatch
;;; ---------------------------------------------------------------------------

(defun assert-released-payload-semantics (event version)
  "Validate the nested payload semantics of one known released event.

EVENT's top-level members have already been checked against the released
disposition; this walks its `data' down to every leaf, because the current
Session builder that receives these payloads assumes every one of them.  VERSION
is the payload generation being read and changes exactly two things: whether a
user message may predate the goal-state member, and how many members a session
reference may carry."
  (let* ((type (getf event :type))
         (seq (getf event :seq))
         (label (%event-label type seq))
         (data (released-v0-record (getf event :data) (%sub-label label "data"))))
    (case type
      (:agent-preset/selected
       (%string-value (getf data :agent-preset) (%sub-label label "agentPreset")))
      (:agent/inbox/spliced
       (%literal-value (getf data :target) '(:next-turn :next-step)
                       (%sub-label label "target"))
       (%count-value (getf data :start) (%sub-label label "start"))
       (when (%member-present-p data :removed-count)
         (%count-value (getf data :removed-count) (%sub-label label "removedCount")))
       (%array-value (getf data :inserted) (%sub-label label "inserted")
                     (lambda (member member-label)
                       (declare (ignore member-label))
                       (%message-value member (format nil "~a inserted message" label)
                                       version :user)))
       (when (%member-present-p data :outcome)
         (%literal-value (getf data :outcome) '(:canceled) (%sub-label label "outcome"))))
      (:approval/asked
       (%non-empty-string (getf data :id) (%sub-label label "id"))
       (%non-empty-string (getf data :tool-name) (%sub-label label "toolName"))
       (when (%member-present-p data :call-id)
         (%non-empty-string (getf data :call-id) (%sub-label label "callId")))
       (when (%member-present-p data :reason)
         (%string-value (getf data :reason) (%sub-label label "reason"))))
      (:approval/decided
       (%non-empty-string (getf data :id) (%sub-label label "id"))
       (%literal-value (getf data :outcome)
                       '(:allowed-once :rejected :cancelled :unavailable)
                       (%sub-label label "outcome")))
      (:approval/policy
       (%literal-value (getf data :policy) '(:ask :never) (%sub-label label "policy"))
       (when (%member-present-p data :source)
         (%literal-value (getf data :source) '(:delegation) (%sub-label label "source"))))
      (:assistant/chunk
       (%coordinate-pair data label)
       (%stream-chunk-value (getf data :chunk) (%sub-label label "chunk")))
      (:assistant/message
       (%coordinate-pair data label)
       (%message-value (getf data :message) (%sub-label label "message") version :assistant)
       (when (%member-present-p data :usage)
         (%token-usage-value (getf data :usage) (%sub-label label "usage")))
       (when (%member-present-p data :interrupted)
         (%literal-value (getf data :interrupted) (list t) (%sub-label label "interrupted"))))
      (:command/done
       (%non-empty-string (getf data :command-id) (%sub-label label "commandId"))
       (%literal-value (getf data :kind) '(:success :error) (%sub-label label "kind"))
       (when (%member-present-p data :text)
         (%string-value (getf data :text) (%sub-label label "text")))
       (when (%member-present-p data :source-event-seq)
         (%earlier-seq (getf data :source-event-seq) seq (%sub-label label "sourceEventSeq"))))
      (:command/run
       (%non-empty-string (getf data :command-id) (%sub-label label "commandId"))
       (%non-empty-string (getf data :name) (%sub-label label "name"))
       (when (%member-present-p data :args)
         (%string-value (getf data :args) (%sub-label label "args")))
       (let ((source (%exact-record (getf data :source) (%sub-label label "source")
                                    '(:kind))))
         (%literal-value (getf source :kind) '(:user) (%sub-label label "source kind"))))
      ((:compaction/start :compaction/end)
       (%non-empty-string (getf data :compaction-id) (%sub-label label "compactionId"))
       (when (%member-present-p data :source-command-id)
         (%non-empty-string (getf data :source-command-id) (%sub-label label "sourceCommandId")))
       (%nullable-value (getf data :turn) (%sub-label label "turn") #'%count-value)
       (when (%member-present-p data :error)
         (%string-value (getf data :error) (%sub-label label "error"))))
      (:compaction/prune
       (%shadowed-value data seq label))
      (:compaction/summary
       (when (and (eq (getf data :llm-stream-call) t)
                  (not (%member-present-p data :raw-output)))
         (error 'session-format-error
                :message (format nil "~a llmStreamCall requires rawOutput" label)))
       (%non-empty-string (getf data :compaction-id) (%sub-label label "compactionId"))
       (when (%member-present-p data :source-command-id)
         (%non-empty-string (getf data :source-command-id) (%sub-label label "sourceCommandId")))
       (%content-blocks-value (getf data :summary) (%sub-label label "summary") version)
       (%shadowed-value data seq label)
       (%non-empty-string (getf data :provider) (%sub-label label "provider"))
       (%non-empty-string (getf data :model) (%sub-label label "model"))
       (when (%member-present-p data :max-tokens)
         (%count-value (getf data :max-tokens) (%sub-label label "maxTokens")))
       (when (%member-present-p data :usage)
         (%token-usage-value (getf data :usage) (%sub-label label "usage")))
       (when (%member-present-p data :raw-output)
         (%content-blocks-value (getf data :raw-output) (%sub-label label "rawOutput") version))
       (when (%member-present-p data :llm-stream-call)
         (%literal-value (getf data :llm-stream-call) (list t)
                         (%sub-label label "llmStreamCall"))))
      (:feedback/record
       (%non-empty-string (getf data :text) (%sub-label label "text")))
      (:goal/change
       (%goal-change-value data label))
      (:hook/invoked
       (%count-value (getf data :turn) (%sub-label label "turn"))
       (%non-empty-string (getf data :point) (%sub-label label "point"))
       (%literal-value (getf data :dialect) '(:claude-code :codex) (%sub-label label "dialect"))
       (when (%member-present-p data :matcher)
         (%string-value (getf data :matcher) (%sub-label label "matcher")))
       (%non-empty-string (getf data :handler-id) (%sub-label label "handlerId")))
      (:hook/result
       (%count-value (getf data :turn) (%sub-label label "turn"))
       (%non-empty-string (getf data :point) (%sub-label label "point"))
       (%non-empty-string (getf data :handler-id) (%sub-label label "handlerId"))
       (%non-empty-string (getf data :decision) (%sub-label label "decision"))
       (when (%member-present-p data :exit-code)
         (%safe-integer-value (getf data :exit-code) (%sub-label label "exitCode")))
       (when (%member-present-p data :stderr-summary)
         (%string-value (getf data :stderr-summary) (%sub-label label "stderrSummary")))
       (when (< (%finite-number-value (getf data :duration-ms) (%sub-label label "durationMs"))
                0)
         (error 'session-format-error
                :message (format nil "~a durationMs must be non-negative" label))))
      (:llm/retry
       (%non-empty-string (getf data :retry-id) (%sub-label label "retryId"))
       (%coordinate-pair data label)
       (%non-empty-string (getf data :provider) (%sub-label label "provider"))
       (%literal-value (getf data :mode) '(:normal :always) (%sub-label label "mode"))
       (%non-empty-string (getf data :policy-key) (%sub-label label "policyKey"))
       (let ((retry (getf data :retry)))
         (%positive-integer-value retry (%sub-label label "retry"))
         (if (eq (getf data :mode) :normal)
             (let ((max-retries (%positive-integer-value (getf data :max-retries)
                                                         (%sub-label label "maxRetries"))))
               (when (> retry max-retries)
                 (error 'session-format-error
                        :message (format nil "~a retry exceeds maxRetries" label))))
             (when (%member-present-p data :max-retries)
               (error 'session-format-error
                      :message (format nil "~a always mode must omit maxRetries" label)))))
       (let ((delay (%finite-number-value (getf data :delay-ms) (%sub-label label "delayMs"))))
         (when (< delay 0)
           (error 'session-format-error
                  :message (format nil "~a delayMs must be non-negative" label)))
         (when (> delay 2147483647)
           (error 'session-format-error
                  :message (format nil "~a delayMs exceeds the timer range" label))))
       (%llm-failure-value (getf data :failure) (%sub-label label "failure")))
      (:llm/retry-started
       (%non-empty-string (getf data :retry-id) (%sub-label label "retryId"))
       (%coordinate-pair data label)
       (%positive-integer-value (getf data :retry) (%sub-label label "retry")))
      (:model/selection
       (%non-empty-string (getf data :provider) (%sub-label label "provider"))
       (%non-empty-string (getf data :model) (%sub-label label "model"))
       (when (%member-present-p data :reasoning-effort)
         (%non-empty-string (getf data :reasoning-effort) (%sub-label label "reasoningEffort"))))
      (:permission/preset
       (%non-empty-string (getf data :preset) (%sub-label label "preset")))
      (:plan/mode
       (%boolean-value (getf data :active) (%sub-label label "active")))
      (:request/context
       (%non-empty-string (getf data :provider) (%sub-label label "provider"))
       (%non-empty-string (getf data :model) (%sub-label label "model"))
       (when (%member-present-p data :context-window)
         (%positive-integer-value (getf data :context-window) (%sub-label label "contextWindow"))))
      (:request/header
       (%request-header-value (getf data :header) (%sub-label label "header"))
       (%literal-value (getf data :reason) '(:initial :resume :change :series)
                       (%sub-label label "reason"))
       (when (%member-present-p data :starts-series)
         (%literal-value (getf data :starts-series) (list t) (%sub-label label "startsSeries"))))
      (:sandbox/mode
       (%literal-value (getf data :mode) '(:read-only :workspace-write :danger-full-access)
                       (%sub-label label "mode"))
       (when (%member-present-p data :source)
         (%literal-value (getf data :source) '(:delegation) (%sub-label label "source"))))
      (:schedule/change
       (%schedule-change-value data label))
      (:session-log-deepseek/delivery-accepted
       (let ((accepted (if (%member-present-p data :session-format-version)
                           (%count-value (getf data :session-format-version)
                                         (%sub-label label "sessionFormatVersion"))
                           0)))
         (when (eql accepted version)
           (%non-empty-string (getf data :session-id) (%sub-label label "sessionId"))
           (%earlier-seq (getf data :through-seq) seq (%sub-label label "throughSeq")))))
      (:session/end-seed
       nil)
      (:session/title
       (%non-empty-string (getf data :title) (%sub-label label "title"))
       (%seq-array (getf data :message-seqs) seq (%sub-label label "messageSeqs") nil)
       (%title-source-value (getf data :source) (%sub-label label "source")))
      (:session/title-llm-request
       (%non-empty-string (getf data :title-provider) (%sub-label label "titleProvider"))
       (%seq-array (getf data :message-seqs) seq (%sub-label label "messageSeqs") t)
       (%model-route-value (getf data :route) (%sub-label label "route"))
       (%string-value (getf data :system) (%sub-label label "system"))
       (%array-value (getf data :messages) (%sub-label label "messages")
                     (lambda (member member-label)
                       (declare (ignore member-label))
                       (%message-value member (format nil "~a message" label) version)))
       (%positive-integer-value (getf data :max-tokens) (%sub-label label "maxTokens")))
      ((:step/end :step/start)
       (%coordinate-pair data label))
      (:subagent/descriptor
       (%subagent-descriptor-value data label))
      (:subagent/model-selection-policy
       (%allowed-models-value (getf data :allowed-models) (%sub-label label "allowedModels")))
      (:team/member
       (%team-selector data label)
       (%team-member-value (getf data :member) (%sub-label label "member")))
      (:team/message/delivered
       (%team-selector data label)
       (%non-empty-string (getf data :message-id) (%sub-label label "messageId"))
       (%non-empty-string (getf data :target-id) (%sub-label label "targetId")))
      (:team/message/queued
       (%team-selector data label)
       (%team-message-value (getf data :message) (%sub-label label "message") version))
      (:team/task
       (%team-selector data label)
       (%team-task-value (getf data :task) (%sub-label label "task")))
      (:todo/write
       (%array-value
        (getf data :todos) (%sub-label label "todos")
        (lambda (member member-label)
          (let ((item (%exact-record member member-label '(:content :status))))
            (%string-value (getf item :content) (%sub-label member-label "content"))
            (%literal-value (getf item :status) '(:pending :in-progress :completed)
                            (%sub-label member-label "status"))))))
      (:tool-workflow/agent-end
       (%workflow-identity data label)
       (%literal-value (getf data :outcome) '(:completed :failed :cancelled)
                       (%sub-label label "outcome")))
      (:tool-workflow/agent-start
       (%workflow-identity data label)
       (%string-value (getf data :label) (%sub-label label "label"))
       (when (%member-present-p data :phase)
         (%string-value (getf data :phase) (%sub-label label "phase")))
       (%non-empty-string (getf data :child-id) (%sub-label label "childId")))
      (:tool-workflow/run-end
       (%non-empty-string (getf data :run-id) (%sub-label label "runId"))
       (%literal-value (getf data :stop-reason) '(:completed :cancelled :error)
                       (%sub-label label "stopReason")))
      (:tool-workflow/run-start
       (%non-empty-string (getf data :run-id) (%sub-label label "runId"))
       (%non-empty-string (getf data :name) (%sub-label label "name")))
      (:tool/call
       (%coordinate-pair data label)
       (%non-empty-string (getf data :call-id) (%sub-label label "callId"))
       (%non-empty-string (getf data :name) (%sub-label label "name"))
       (%string-value (getf data :arguments) (%sub-label label "arguments")))
      ((:tool/code-dispatch :tool/code-dispatch-start)
       ;; The two dispatcher event types the released dispositions name.  The
       ;; generated vocabulary spells the same two events `tool/ptc-dispatch',
       ;; which is a divergence in the original the port keeps rather than
       ;; repairs: this validator only ever sees a type the disposition admits.
       (%non-empty-string (getf data :root-call-id) (%sub-label label "rootCallId"))
       (%non-empty-string (getf data :parent-call-id) (%sub-label label "parentCallId"))
       (%non-empty-string (getf data :sub-call-id) (%sub-label label "subCallId"))
       (%non-empty-string (getf data :name) (%sub-label label "name"))
       (when (eq type :tool/code-dispatch)
         (%boolean-value (getf data :is-error) (%sub-label label "isError"))
         (%content-blocks-value (getf data :content) (%sub-label label "content") version)))
      (:tool/result
       (%coordinate-pair data label)
       (%message-value (getf data :message) (%sub-label label "message") version :tool)
       (when (%member-present-p data :error)
         (let ((failure (%exact-record (getf data :error) (%sub-label label "error")
                                       '(:name :code))))
           (%non-empty-string (getf failure :name) (%sub-label label "error name"))
           (%non-empty-string (getf failure :code) (%sub-label label "error code")))))
      (:turn/end
       (%count-value (getf data :turn) (%sub-label label "turn"))
       (%turn-end-reason-value (getf data :reason) (%sub-label label "reason")))
      (:turn/start
       (%count-value (getf data :turn) (%sub-label label "turn")))
      (:user/message
       (%message-value data label version :user))
      (:web/deepseek-search-llm-request
       (%non-empty-string (getf data :endpoint) (%sub-label label "endpoint"))
       (%non-empty-string (getf data :api-version) (%sub-label label "apiVersion"))
       (%deep-seek-search-body-value (getf data :body) (%sub-label label "body")))
      (t
       (error 'session-format-error
              :message (format nil "released payload validator is missing event ~a"
                               (%key-text type)))))
    nil))
