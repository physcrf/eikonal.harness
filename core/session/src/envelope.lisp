;;;; envelope.lisp --- the event and header boundary
;;;;
;;;; The half of `index.ts` that validates a value crossing into a session: the
;;;; storage header, the fixed event envelope, and the event-specific shapes a
;;;; replay needs to be safe.  Upstream keeps it in the same file as the session
;;;; object; it is split out here because the session object and the store that
;;;; owns it already fill one file each, and this is the third concern.
;;;;
;;;; Two admissions exist, and the difference between them is ownership, not
;;;; strictness.  ADOPT-SESSION-EVENT takes a value graph no producer retains and
;;;; freezes its message without copying; SNAPSHOT-SESSION-EVENT takes a borrowed
;;;; value and detaches it first.  A caller that cannot promise exclusive
;;;; ownership must use the second.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An event type is a keyword
;;;;     Upstream an event type is a string.  Here it is a keyword, which is what
;;;;     this port spells a closed set of names with, so a value parsed from a
;;;;     durable log must have its type interned before it reaches this boundary.
;;;;     That interning belongs to the persistence plugin, which is where the
;;;;     JSON-to-plist mapping happens anyway.
;;;;   A stated key holding NIL is visible
;;;;     `Object.hasOwn' sees `{system: undefined}'; a value read does not.  Every
;;;;     optional field this file checks is therefore read by KEY PRESENCE, not by
;;;;     value: the envelope's `data' and `ignorable', the request header's
;;;;     `system', and the header's `cwd', `parentSession', `isSeeded', `origin',
;;;;     `delegationDepth', and `agentPreset'.  A stated entry holding NIL is
;;;;     refused exactly as upstream refuses it, while an absent one passes.
;;;;     `isSeeded' is also the one field whose original type is `boolean', so it
;;;;     must be stated AND hold T or :FALSE — see %JSON-BOOLEAN-P.
;;;;   `Reflect.getPrototypeOf' has no counterpart
;;;;     The restored-header path probes a value's prototype to refuse a class
;;;;     instance; a plist has no prototype to forge, so the record check stands
;;;;     in for both halves of that test.
;;;;   `structuredClone' is `SNAPSHOT-JSON-VALUE'
;;;;     The original's snapshot is a clone that preserves any value JavaScript
;;;;     can carry.  This port's is the lossless-JSON copy, which refuses a
;;;;     function, a symbol, an infinity, and anything else with no JSON
;;;;     spelling.  A session event is JSON by contract, so the narrower reading
;;;;     is the one the durable log needs.
;;;;   The four message event types are declared once
;;;;     `index.ts' declares `isMessageEventType' over the same four names
;;;;     `surface.ts' declares `SURFACE_EVENT_TYPES' with.  The port keeps
;;;;     SURFACE-ELIGIBLE-TYPE-P and reads it from both places.

(in-package #:dsh.core.session)

;;; ---------------------------------------------------------------------------
;;; The storage header
;;; ---------------------------------------------------------------------------

(defun validate-session-header (id input)
  "Validate one detached creation header, and freeze it in place.

ID is the session identity the header must mirror.  Every scalar field is
checked here because the header is what a resume keys off: a cwd that is not
absolute, a version this build does not write, or a delegation depth that is not
a safe integer would make a later read reconstruct a different session."
  (unless (%record-p input)
    (error "session header is not a plain JSON record"))
  (when (%stated-key-p input :seed-length)
    (error "session header has invalid field \"seed-length\""))
  (unless (eql (getf input :version) +session-format-version+)
    (error "session header version must be ~d, got ~s"
           +session-format-version+ (getf input :version)))
  (unless (equal (getf input :id) id)
    (error "session header id ~s does not match session id ~s" (getf input :id) id))
  (unless (%safe-integer-p (getf input :created-at))
    (error "session header createdAt must be a non-negative safe integer"))
  (when (%stated-key-p input :cwd)
    (let ((cwd (getf input :cwd)))
      (unless (stringp cwd) (error "session header cwd must be a string"))
      (unless (absolute-path-p cwd)
        (error "session header cwd must be an absolute path, got ~s" cwd))))
  (when (and (%stated-key-p input :parent-session)
             (not (stringp (getf input :parent-session))))
    (error "session header parentSession must be a string"))
  ;; A JSON boolean is a stated field holding T or :FALSE — NIL is JSON null, and
  ;; absence is absence.  This is the one header field a resume keys off, so the
  ;; three must not collapse into each other; see the file header.
  (unless (and (%stated-key-p input :is-seeded)
               (%json-boolean-p (getf input :is-seeded)))
    (error "session header isSeeded must be a boolean"))
  (when (and (%stated-key-p input :origin)
             (not (eq (getf input :origin) :subagent)))
    (error "session header origin must be \"subagent\""))
  (when (and (%stated-key-p input :delegation-depth)
             (not (%safe-integer-p (getf input :delegation-depth))))
    (error "session header delegationDepth must be a non-negative safe integer"))
  (when (and (%stated-key-p input :agent-preset)
             (not (stringp (getf input :agent-preset))))
    (error "session header agentPreset must be a string"))
  (deep-freeze input))

(defun validate-restored-session-header (id input)
  "Validate one exclusively owned persistence header, and freeze it in place.

See the file header for why the original's prototype probe has no counterpart."
  (unless (%record-p input)
    (error "session header is not a plain JSON record"))
  (validate-session-header id input))

(defun snapshot-session-header (id &optional source)
  "Detach, validate, and freeze the creation metadata a session publishes.

SOURCE is the caller's borrowed header, or NIL to synthesize the minimal current
header a session created without one gets: the current format version, ID, the
current time, and no lineage.  A session therefore always has a header."
  (let ((input (or source
                   (list :version +session-format-version+
                         :id id
                         :created-at (cosmokit:now-milliseconds)
                         :is-seeded :false))))
    (multiple-value-bind (snapshot present) (snapshot-json-value input)
      (unless present (error "session header is not losslessly JSON-serializable"))
      (validate-session-header id snapshot))))

;;; ---------------------------------------------------------------------------
;;; Message shape
;;; ---------------------------------------------------------------------------

(defparameter +message-role-by-type+
  '((:system/message . :system)
    (:user/message . :user)
    (:assistant/message . :assistant)
    (:tool/result . :user))
  "The conversation role each message-producing event type must carry.

A `tool/result' is a user-role message: the tool's answer enters the transcript
as something the model is told, not something it said.")

(defun has-provider-model (value)
  "Whether VALUE carries a non-empty provider and model pair.

A route is named by two non-empty strings; an empty one would make two different
requests compare equal."
  (and (%record-p value)
       (let ((provider (getf value :provider))
             (model (getf value :model)))
         (and (stringp provider) (plusp (length provider))
              (stringp model) (plusp (length model))))))

(defun assert-message-event-shape (event subject)
  "Validate only the event-specific invariants needed to replay a message.

Plugin-owned block details are deliberately not validated: a producer may put
its own block type in a user message, and this boundary must not be the place
that refuses it."
  (let ((type (event-type event)))
    (unless (surface-eligible-type-p type)
      (return-from assert-message-event-shape nil))
    (let* ((data (event-data event))
           (record (and (%record-p data) data))
           (message (if (eq type :user/message) record (getf record :message))))
      (unless (and (%record-p message)
                   (let ((id (getf message :id)))
                     (and (stringp id) (plusp (length id)))))
        (error "~a lacks an identified message" subject))
      (let ((expected (cdr (assoc type +message-role-by-type+))))
        (unless (eq (getf message :role) expected)
          (error "~a message must have role ~a" subject (%type-name expected))))
      (let ((source (getf message :source)))
        (unless (and (%record-p source)
                     (keywordp (getf source :kind))
                     (plusp (length (string (getf source :kind)))))
          (error "~a message has invalid source" subject))
        (unless (%array-p (getf message :content))
          (error "~a message has invalid content" subject))
        (case type
          (:system/message
           (let ((plugin (getf source :plugin)))
             (unless (and (eq (getf source :kind) :plugin)
                          (stringp plugin)
                          (plusp (length plugin)))
               (error "~a message must have plugin source" subject))))
          (:assistant/message
           (unless (and (eq (getf source :kind) :model) (has-provider-model source))
             (error "~a message must have model source" subject)))
          (:tool/result
           (let ((call-id (getf source :call-id)))
             (unless (and (eq (getf source :kind) :tool)
                          (stringp call-id)
                          (plusp (length call-id)))
               (error "~a message must have tool source" subject))
             (let* ((content (getf message :content))
                    (block (and (= (length content) 1) (aref content 0))))
               (unless (and (%record-p block)
                            (eq (getf block :type) :tool-result)
                            (%array-p (getf block :content)))
                 (error "~a message must contain one tool-result block" subject))
               (unless (equal (getf block :tool-call-id) call-id)
                 (error "~a message has mismatched tool call ids" subject))))))))))

;;; ---------------------------------------------------------------------------
;;; The fixed envelope
;;; ---------------------------------------------------------------------------

(defparameter +event-envelope-keys+
  '(:type :seq :time :data :surface-op :source-event-seqs :ignorable)
  "The only keys an event may carry.

The original refuses an unknown own key rather than ignoring it: a field the
envelope does not name is a field no reader will read, so accepting it would
mean storing something the log cannot round-trip.")

(defparameter +current-llm-shape-types+
  '(:request/header :system/message :user/message
    :assistant/attempt :assistant/message :tool/result)
  "The event types whose payload is checked against the current LLM vocabulary.

A log written before the current vocabulary may parse and still reconstruct a
wrong session, so the request header and the message-carrying events are checked
at the seed boundary rather than trusted.")

(defun assert-assistant-settlement-shape (data type index)
  "Validate the fields restored session logic reads from an assistant settlement.

The embedded stream stays opaque: this checks that the settlement names a turn
and a step and carries a stream array, not what the stream holds."
  (unless (and (%safe-integer-p (getf data :turn))
               (%safe-integer-p (getf data :step))
               (%array-p (getf data :stream)))
    (error "seed ~a at index ~d has invalid settlement fields" (%type-name type) index)))

(defparameter +allowed-adapter-default-keys+ '(:reasoning-effort :max-tokens)
  "The config fields an adapter-default record may mark as materialized.")

(defun assert-adapter-defaults (value config index)
  "Validate adapter-default markers imported from a durable request header.

A marker says the exact adapter materialized that field, so a marker for a field
the config does not state is refused: it would claim a provenance that is not
there.  NIL is an absent record; see the file header."
  (when value
    (unless (%record-p value)
      (error "seed request/header at index ~d has invalid adapterDefaults" index))
    (when (or (some (lambda (key) (not (member key +allowed-adapter-default-keys+)))
                    (%plist-keys value))
              (loop for tail = value then (cddr tail)
                    while (consp tail)
                    thereis (not (eq (cadr tail) t)))
              (and (eq (getf value :reasoning-effort) t)
                   (not (%stated-key-p config :reasoning-effort)))
              (and (eq (getf value :max-tokens) t)
                   (not (%stated-key-p config :max-tokens))))
      (error "seed request/header at index ~d has invalid adapterDefaults" index))))

(defun assert-current-llm-shape (event index)
  "Reject obsolete request headers and malformed messages at the seed boundary."
  (let* ((data (event-data event))
         (record (and (%record-p data) data))
         (type (event-type event)))
    (when (eq type :request/header)
      (let* ((header (getf record :header))
             (config (getf header :config)))
        (unless (has-provider-model config)
          (error "seed request/header at index ~d lacks provider/model" index))
        (let ((effort (getf config :reasoning-effort)))
          (when (and effort (or (not (stringp effort)) (zerop (length effort))))
            (error "seed request/header at index ~d has an invalid reasoningEffort" index)))
        (assert-adapter-defaults (getf header :adapter-defaults) config index)
        (unless (member (getf record :reason) '(:initial :resume :change :series))
          (error "seed request/header at index ~d has an invalid reason" index))
        (let ((starts-series (getf record :starts-series)))
          (when (and starts-series (not (eq starts-series t)))
            (error "seed request/header at index ~d has an invalid startsSeries marker"
                   index)))))
    (when (eq type :assistant/attempt)
      (assert-assistant-settlement-shape record type index)
      (return-from assert-current-llm-shape nil))
    (unless (surface-eligible-type-p type)
      (return-from assert-current-llm-shape nil))
    (assert-message-event-shape event (format nil "seed ~a at index ~d"
                                              (%type-name type) index))
    (when (eq type :assistant/message)
      (assert-assistant-settlement-shape record type index))))

(defun assert-session-event-envelope (value index)
  "Validate the fixed event envelope after one-pass JSON materialization.

INDEX locates the event in a seed array.  The `data' key must be stated, which
is what tells a payload that is null from a payload that is missing — the one
place the original's `undefined' and `null' both matter."
  (unless (%record-p value)
    (error "seed event at index ~d has an invalid event envelope" index))
  (dolist (key (%plist-keys value))
    (unless (member key +event-envelope-keys+)
      (error "seed event at index ~d has an invalid event envelope" index)))
  (let ((type (getf value :type))
        (seq (getf value :seq))
        (time (getf value :time)))
    (unless (and (keywordp type)
                 (%safe-integer-p seq)
                 (integerp time)
                 (<= (abs time) +max-safe-integer+)
                 (%stated-key-p value :data)
                 ;; `ignorable' is read by presence: an absent marker means the
                 ;; event is required, and a stated one must be exactly T.  The
                 ;; original's `!== undefined && !== true' refuses a stated
                 ;; `null' too, which a value read would silently accept.
                 (or (not (%stated-key-p value :ignorable))
                     (eq (getf value :ignorable) t)))
      (error "seed event at index ~d has an invalid event envelope" index))
    (validate-session-event-data value
                                 (format nil "seed ~a at index ~d"
                                         (%type-name type) index))
    (when (member type +current-llm-shape-types+)
      (assert-current-llm-shape value index))))

;;; ---------------------------------------------------------------------------
;;; The two admissions
;;; ---------------------------------------------------------------------------

(defun adopt-session-event (event)
  "Validate an exclusively owned event and freeze its identified message.

The caller transfers a value graph no producer retains and that shares no
mutable children with another event.  The event is not copied: it is validated
and answered, so a caller that cannot promise exclusive ownership must use
SNAPSHOT-SESSION-EVENT instead.

History relations are not checked here — only the event's own surface metadata,
request-header fields, and message invariants.  A replacement may name a range
that does not exist in any surface, because whether it does is a property of a
log, and this boundary has none."
  (let ((subject (format nil "session event at seq ~a" (%seq-text (event-seq event)))))
    (validate-session-event-data event subject)
    (validate-surface-metadata event)
    (assert-message-event-shape event subject)
    (case (event-type event)
      (:user/message (deep-freeze (event-data event)))
      ((:system/message :assistant/message :tool/result)
       (deep-freeze (getf (event-data event) :message)))
      (t nil))
    event))

(defun snapshot-session-event (event)
  "Detach EVENT while preserving deep immutability for its identified message.

The answer shares no structure with EVENT, so a later write to the caller's
value cannot reach the log; the message it carries is frozen in place."
  (multiple-value-bind (copy present) (snapshot-json-value event)
    (unless present (error "session event is not losslessly JSON-serializable"))
    (adopt-session-event copy)))
