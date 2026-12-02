;;;; fold.lisp --- the strict decoder and the pure replay fold
;;;;
;;;; Port of `goal/goal/src/{runtime.ts,fold.ts,domain.ts,types.ts}'.  A durable
;;;; `goal/change' event carries either the whole post-mutation goal snapshot or a
;;;; clear tombstone; the fold validates whichever it reads against the goal the
;;;; preceding events established, so a corrupt log is refused rather than folded
;;;; into a plausible-looking state.  `user/message' events attributed to the goal
;;;; advance the admitted-round counter, and nothing else in the log is read.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Payloads are plists keyed by hyphenated keywords
;;;;     Every durable member is a plist entry whose key is a keyword, so
;;;;     `value['maxGoalRounds']' reads `(GETF value :MAX-GOAL-ROUNDS)'.  A member
;;;;     absent and a member JSON-false both read NIL — the one place this port
;;;;     cannot tell the original's `undefined' from `false' — and no durable
;;;;     member upstream is meaningfully false.
;;;;   A discriminated value is read by name, not by spelling
;;;;     `value['kind'] === "goal/change"' becomes a name comparison, because a
;;;;     restoration interns the discriminant to the keyword `:GOAL/CHANGE' while
;;;;     a hand-built payload may still spell it as a string.  The operation and
;;;;     the phase are read the same way and answered as keywords, the port's
;;;;     spelling of an enumerated wire value.
;;;;   `undefined' has no counterpart, so the decoder answers NIL
;;;;     `decodeGoalChange' answers `undefined' for a value that does not declare
;;;;     itself a goal change; the port answers NIL, which answers the same
;;;;     question at every call site.  A decoded change is never NIL, being a
;;;;     non-empty plist.
;;;;   Key sets are compared by name, and a report spells them camelCase
;;;;     `Object.keys(v).sort().join(',')' compares the member set; the port sorts
;;;;     lower-case keyword names and compares those.  A refusal quotes the
;;;;     upstream field names, so the expected set is rendered back to camelCase.
;;;;   The round source keys are the message's own
;;;;     `source.goalId' reads `:GOAL-ID', the released wire spelling
;;;;     SESSION-FORMAT-V0-TO-V1 and its tests already fix for a goal-sourced
;;;;     message.
;;;;   The blocker code pattern is a CL-PPCRE scanner, and failures are conditions
;;;;     Anchored with `\\A' and `\\z', which are JavaScript's `^' and `$' without
;;;;     the multiline flag; CL-PPCRE's `$' would also admit a trailing newline.
;;;;     Every refusal the fold authors is a GOAL-FOLD-ERROR carrying the upstream
;;;;     sentence.
;;;;   The durable constants are defined here
;;;;     +GOAL-CHANGE-VERSION+, +GOAL-PROJECTION-KEY+, and +MAX-SAFE-INTEGER+ are
;;;;     the module's own durable vocabulary; a consumer names them through this
;;;;     package's exports.

(in-package #:eikonal.harness.native.goal)

;;; ---------------------------------------------------------------------------
;;; The durable spellings
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +goal-change-version+ 1
  :test #'equalp
  :documentation "The only durable goal-change version this fold accepts.")

(alexandria:define-constant +goal-projection-key+ "goal"
  :test #'equalp
  :documentation "The projection key the goal unit registers under.")

(alexandria:define-constant +goal-operations+
    '(:create :edit :pause :resume :complete :block :clear)
  :test #'equalp
  :documentation "Every state-changing verb a durable goal change records.")

(alexandria:define-constant +snapshot-operations+
    '(:create :edit :pause :resume :complete :block)
  :test #'equalp
  :documentation "Every operation that writes a whole goal snapshot.

`clear' is the other operation, and writes a tombstone instead.")

(alexandria:define-constant +goal-phases+ '(:active :paused :blocked :complete)
  :test #'equalp
  :documentation "Every durable lifecycle phase.")

(alexandria:define-constant +min-safe-integer+ -9007199254740991
  :test #'equalp
  :documentation "The smallest integer JavaScript represents exactly, -(2^53 - 1).")

(alexandria:define-constant +max-safe-integer+ 9007199254740991
  :test #'equalp
  :documentation "The largest integer JavaScript represents exactly, 2^53 - 1.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.

`normalized' upstream means trimmed, and the wider Unicode set the original also
strips cannot appear in an objective or a blocker explanation this module writes.")

(defparameter +lower-kebab-scanner+
  (cl-ppcre:create-scanner "\\A[a-z][a-z0-9]*(?:-[a-z0-9]+)*\\z")
  "The lower-kebab-case code pattern the blocker decoder enforces.")

;;; ---------------------------------------------------------------------------
;;; Reading a JSON record
;;; ---------------------------------------------------------------------------

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

(defun %record-p (value)
  "Whether VALUE is a JSON record rather than an array or a scalar.

An empty object is +EMPTY-OBJECT+ here, a keyword, and every other record is a
plist; a JSON array is a vector, so nothing else qualifies."
  (or (eq value +empty-object+) (consp value)))

(defun %field (record key)
  "KEY's value in RECORD, or NIL when RECORD is not a record or lacks KEY."
  (when (consp record)
    (getf record key)))

(defun %key-name (key)
  "KEY as the lower-case member name the port compares and reports."
  (etypecase key
    (string key)
    (symbol (string-downcase (symbol-name key)))))

(defun %record-keys (record)
  "RECORD's keys, or NIL when RECORD is not a record."
  (cond ((eq record +empty-object+) '())
        ((consp record) (loop for tail on record by #'cddr collect (car tail)))
        (t nil)))

(defun %keys-are (record expected)
  "Whether RECORD is a record whose key set is exactly EXPECTED's.

Compared by lower-case name, the original's sorted-`join' comparison."
  (and (%record-p record)
       (equal (sort (mapcar #'%key-name (%record-keys record)) #'string<)
              (sort (mapcar #'%key-name expected) #'string<))))

(defun %split-hyphens (text)
  "TEXT split on `-', keeping empty fields."
  (loop with start = 0
        for position = (position #\- text :start start)
        collect (subseq text start position)
        while position
        do (setf start (1+ position))))

(defun %camel-name (key)
  "KEY as the upstream member name, camelCase.

`max-goal-rounds' reads `maxGoalRounds', which is how a refusal names the field a
caller misspelled."
  (let ((parts (%split-hyphens (%key-name key))))
    (if (null parts)
        ""
        (apply #'concatenate 'string
               (first parts)
               (mapcar #'string-capitalize (rest parts))))))

(defun %joined-names (keys)
  "KEYS as the comma-joined camelCase list a refusal quotes."
  (format nil "~{~a~^,~}" (mapcar #'%camel-name keys)))

(defun %render-value (value)
  "VALUE as JavaScript's `String(VALUE)' renders it.

An absent member reads `undefined', JSON null reads `null', and JSON true reads
`true'.  A member that is absent and one that is JSON false both arrive NIL here,
so the `undefined' spelling is what this renders; no durable goal member whose text
reaches a caller is meaningfully false."
  (cond ((null value) "undefined")
        ((json-null-p value) "null")
        ((eq value t) "true")
        ((stringp value) value)
        ((keywordp value) (%key-name value))
        (t (princ-to-string value))))

(defun %name-text (value)
  "VALUE as the lower-case name the messages spell, for a phase or an operation."
  (if (stringp value) value (%key-name value)))

(defun %spelling-of (value candidates)
  "The member of CANDIDATES that VALUE names, or NIL when it names none.

VALUE may be the keyword the port writes or the string the wire carries; the
comparison is on the lower-case name either way."
  (when (or (stringp value) (symbolp value))
    (find (%key-name value) candidates :key #'%key-name :test #'string=)))

;;; ---------------------------------------------------------------------------
;;; Integers
;;; ---------------------------------------------------------------------------

(defun %safe-integer-p (value)
  "Whether VALUE is an integer JavaScript represents exactly."
  (and (integerp value) (<= +min-safe-integer+ value +max-safe-integer+)))

(defun %positive-integer (value field)
  "VALUE as a positive safe integer, or refuse naming FIELD."
  (unless (and (%safe-integer-p value) (>= value 1))
    (error 'goal-fold-error
           :message (format nil "goal change ~a must be a positive safe integer" field)))
  value)

(defun %non-negative-integer (value field)
  "VALUE as a non-negative safe integer, or refuse naming FIELD."
  (unless (and (%safe-integer-p value) (>= value 0))
    (error 'goal-fold-error
           :message (format nil "goal change ~a must be a non-negative safe integer" field)))
  value)

;;; ---------------------------------------------------------------------------
;;; The mutable accumulator
;;; ---------------------------------------------------------------------------

(defstruct (goal-fold-state (:constructor %make-goal-fold-state))
  "Mutable accumulator kept private to the pure fold."

  goal
  (rounds-started 0)
  created-at
  updated-at
  last-ref
  (seen-goal-ids '()))

(defun empty-goal-fold-state ()
  "Build an empty replay accumulator."
  (%make-goal-fold-state))

;;; ---------------------------------------------------------------------------
;;; Decoding one change
;;; ---------------------------------------------------------------------------

(defun %decode-block-reason (value)
  "Decode one canonical blocker explanation."
  (unless (%keys-are value '(:code :message))
    (error 'goal-fold-error
           :message "goal change goal.blockedReason must have exactly code and message fields"))
  (let ((code (%field value :code))
        (message (%field value :message)))
    (unless (and (stringp code) (cl-ppcre:scan +lower-kebab-scanner+ code))
      (error 'goal-fold-error
             :message "goal change goal.blockedReason.code must be lower-kebab-case"))
    (unless (and (stringp message)
                 (plusp (length (%trim message)))
                 (string= message (%trim message)))
      (error 'goal-fold-error
             :message "goal change goal.blockedReason.message must be non-empty and normalized"))
    (list :code code :message message)))

(defun %decode-snapshot (value)
  "Decode and validate one goal snapshot."
  (unless (%record-p value)
    (error 'goal-fold-error :message "goal change goal must be a record"))
  (let ((id (%field value :id)))
    (unless (and (stringp id) (plusp (length id)))
      (error 'goal-fold-error :message "goal change goal.id must be a non-empty string")))
  (let ((objective (%field value :objective)))
    (unless (and (stringp objective)
                 (plusp (length (%trim objective)))
                 (string= objective (%trim objective)))
      (error 'goal-fold-error
             :message "goal change goal.objective must be non-empty and normalized")))
  (let ((phase (%spelling-of (%field value :phase) +goal-phases+)))
    (unless phase
      (error 'goal-fold-error :message "goal change goal.phase is invalid"))
    (let ((expected (if (eq phase :blocked)
                        '(:blocked-reason :id :max-goal-rounds :objective :phase :revision)
                        '(:id :max-goal-rounds :objective :phase :revision))))
      (unless (%keys-are value expected)
        (error 'goal-fold-error
               :message (format nil "goal change goal for phase ~a must have exactly ~a fields"
                                (%name-text phase) (%joined-names expected))))
      (append (list :id (%field value :id)
                    :revision (%positive-integer (%field value :revision) "goal.revision")
                    :objective (%field value :objective)
                    :phase phase
                    :max-goal-rounds (%positive-integer (%field value :max-goal-rounds)
                                                        "goal.maxGoalRounds"))
              (when (eq phase :blocked)
                (list :blocked-reason (%decode-block-reason (%field value :blocked-reason))))))))

(defun %decode-ref (value)
  "Decode and validate one goal ref."
  (unless (%keys-are value '(:id :revision))
    (error 'goal-fold-error
           :message "goal clear tombstone must have exactly id and revision fields"))
  (let ((id (%field value :id)))
    (unless (and (stringp id) (plusp (length id)))
      (error 'goal-fold-error :message "goal clear tombstone id must be a non-empty string"))
    (list :id id
          :revision (%positive-integer (%field value :revision) "cleared.revision"))))

(defun decode-goal-change (value)
  "Decode VALUE when it declares itself a goal change.

Answers NIL for a value of another kind; a malformed goal change fails replay
loudly with a GOAL-FOLD-ERROR."
  (unless (and (%record-p value)
               (%spelling-of (%field value :kind) '(:goal/change)))
    (return-from decode-goal-change nil))
  (unless (eql (%field value :version) +goal-change-version+)
    (error 'goal-fold-error
           :message (format nil "unsupported goal change version ~a"
                            (%render-value (%field value :version)))))
  (let ((operation (%spelling-of (%field value :operation) +goal-operations+)))
    (if (eq operation :clear)
        (let ((expected '(:cleared :cleared-at :kind :operation :version)))
          (unless (%keys-are value expected)
            (error 'goal-fold-error
                   :message (format nil "goal clear change must have exactly ~a fields"
                                    (%joined-names expected))))
          (list :kind :goal/change
                :version +goal-change-version+
                :operation :clear
                :cleared (%decode-ref (%field value :cleared))
                :cleared-at (%non-negative-integer (%field value :cleared-at) "clearedAt")))
        (progn
          (unless (member operation +snapshot-operations+)
            (error 'goal-fold-error :message "goal change operation is invalid"))
          (let ((expected '(:created-at :goal :kind :operation :rounds-started
                            :updated-at :version)))
            (unless (%keys-are value expected)
              (error 'goal-fold-error
                     :message (format nil "goal snapshot change must have exactly ~a fields"
                                      (%joined-names expected))))
            (let ((created-at (%non-negative-integer (%field value :created-at) "createdAt"))
                  (updated-at (%non-negative-integer (%field value :updated-at) "updatedAt")))
              (when (< updated-at created-at)
                (error 'goal-fold-error
                       :message "goal change updatedAt cannot precede createdAt"))
              (list :kind :goal/change
                    :version +goal-change-version+
                    :operation operation
                    :goal (%decode-snapshot (%field value :goal))
                    :rounds-started (%non-negative-integer (%field value :rounds-started)
                                                           "roundsStarted")
                    :created-at created-at
                    :updated-at updated-at)))))))

(defun goal-source (source)
  "Narrow a message's attribution to a valid goal source, or NIL.

A source of another kind is not this fold's business; a goal source that is not
well formed fails the replay."
  (unless (%spelling-of (%field source :kind) '(:goal))
    (return-from goal-source nil))
  (let ((goal-id (%field source :goal-id))
        (revision (%field source :revision))
        (round (%field source :round)))
    (unless (and (stringp goal-id)
                 (plusp (length goal-id))
                 (%safe-integer-p revision) (>= revision 1)
                 (%safe-integer-p round) (>= round 1))
      (error 'goal-fold-error :message "goal message source is invalid"))
    source))

;;; ---------------------------------------------------------------------------
;;; Applying one change
;;; ---------------------------------------------------------------------------

(defun goal-change-ref (change)
  "The revision identity CHANGE carries, whether snapshot or tombstone."
  (if (eq (%spelling-of (%field change :operation) +goal-operations+) :clear)
      (%field change :cleared)
      (let ((goal (%field change :goal)))
        (list :id (%field goal :id) :revision (%field goal :revision)))))

(defun %require-same-definition (current next operation)
  "Require the two snapshots to share what only `edit' may replace."
  (unless (and (equal (%field next :objective) (%field current :objective))
               (eql (%field next :max-goal-rounds) (%field current :max-goal-rounds)))
    (error 'goal-fold-error
           :message (format nil "goal ~a cannot change objective or maxGoalRounds"
                            (%name-text operation)))))

(defun %require-next-revision (current next operation)
  "Require NEXT to be one exact revision of the current goal."
  (unless (and (equal (%field next :id) (%field current :id))
               (eql (%field next :revision) (1+ (%field current :revision))))
    (error 'goal-fold-error
           :message (format nil "goal ~a must advance the current goal by one revision"
                            (%name-text operation)))))

(defun %validate-snapshot-transition (state change current)
  "Validate one non-create snapshot operation against the preceding projection."
  (let ((next (%field change :goal))
        (operation (%field change :operation)))
    (%require-next-revision current next operation)
    (when (null (goal-fold-state-updated-at state))
      (error 'goal-fold-error :message "current goal fold lacks updatedAt"))
    (unless (and (eql (%field change :created-at) (goal-fold-state-created-at state))
                 (>= (%field change :updated-at) (goal-fold-state-updated-at state))
                 (eql (%field change :rounds-started) (goal-fold-state-rounds-started state)))
      (error 'goal-fold-error
             :message (format nil "goal ~a does not preserve the current counters and timestamps"
                              (%name-text operation))))
    (case operation
      (:edit
       (unless (and (eql (%field next :phase) (%field current :phase))
                    (equal (%field next :blocked-reason) (%field current :blocked-reason)))
         (error 'goal-fold-error :message "goal edit cannot change phase or blocked reason")))
      (:pause
       (%require-same-definition current next operation)
       (unless (and (eql (%field current :phase) :active)
                    (eql (%field next :phase) :paused))
         (error 'goal-fold-error :message "goal pause has an invalid phase transition")))
      (:resume
       (%require-same-definition current next operation)
       (unless (and (member (%field current :phase) '(:active :paused :blocked))
                    (eql (%field next :phase) :active)
                    (< (goal-fold-state-rounds-started state)
                       (%field next :max-goal-rounds)))
         (error 'goal-fold-error
                :message "goal resume has an invalid phase transition or exhausted round budget")))
      (:complete
       (%require-same-definition current next operation)
       (unless (and (not (eq (%field current :phase) :complete))
                    (eql (%field next :phase) :complete))
         (error 'goal-fold-error :message "goal complete has an invalid phase transition")))
      (:block
       (%require-same-definition current next operation)
       (unless (and (eql (%field current :phase) :active)
                    (eql (%field next :phase) :blocked))
         (error 'goal-fold-error :message "goal block has an invalid phase transition")))
      (:create
       (error 'goal-fold-error
              :message "goal create cannot be validated as a current-goal transition"))
      (otherwise
       (error 'goal-fold-error :message "unknown goal snapshot operation")))))

(defun apply-goal-change (state change)
  "Validate and apply one decoded CHANGE to a mutable accumulator."
  (let* ((operation (%spelling-of (%field change :operation) +goal-operations+))
         (ref (goal-change-ref change)))
    (if (eq operation :clear)
        (let ((current (goal-fold-state-goal state)))
          (when (null current)
            (error 'goal-fold-error :message "goal clear requires a current goal"))
          (%require-next-revision current (%field change :cleared) operation)
          (when (null (goal-fold-state-updated-at state))
            (error 'goal-fold-error :message "current goal fold lacks updatedAt"))
          (when (< (%field change :cleared-at) (goal-fold-state-updated-at state))
            (error 'goal-fold-error
                   :message "goal clear timestamp cannot precede the current goal update"))
          (setf (goal-fold-state-goal state) nil
                (goal-fold-state-rounds-started state) 0
                (goal-fold-state-created-at state) nil
                (goal-fold-state-updated-at state) nil
                (goal-fold-state-last-ref state) ref))
        (progn
          (if (eq operation :create)
              (let ((goal (%field change :goal))
                    (current (goal-fold-state-goal state)))
                (when (or (/= (%field goal :revision) 1)
                          (not (eq (%field goal :phase) :active))
                          (/= (%field change :rounds-started) 0)
                          (and current (not (eq (%field current :phase) :complete)))
                          (member (%field goal :id) (goal-fold-state-seen-goal-ids state)
                                  :test #'equal))
                  (error 'goal-fold-error
                         :message "goal create requires a fresh active revision-one goal with zero rounds"))
                (setf (goal-fold-state-seen-goal-ids state)
                      (append (goal-fold-state-seen-goal-ids state)
                              (list (%field goal :id)))))
              (let ((current (goal-fold-state-goal state)))
                (when (null current)
                  (error 'goal-fold-error
                         :message (format nil "goal ~a requires a current goal"
                                          (%name-text operation))))
                (%validate-snapshot-transition state change current)))
          (setf (goal-fold-state-goal state) (%field change :goal)
                (goal-fold-state-rounds-started state) (%field change :rounds-started)
                (goal-fold-state-created-at state) (%field change :created-at)
                (goal-fold-state-updated-at state) (%field change :updated-at)
                (goal-fold-state-last-ref state) ref)))
    (values)))

;;; ---------------------------------------------------------------------------
;;; Folding a log
;;; ---------------------------------------------------------------------------

(defun apply-goal-event (state event)
  "Apply one session EVENT to the strict durable goal fold."
  (case (event-type event)
    (:goal/change
     (let ((change (decode-goal-change (event-data event))))
       (unless change
         (error 'goal-fold-error
                :message (format nil "goal change at session event ~a has an invalid kind"
                                 (event-seq event))))
       (apply-goal-change state change)))
    (:user/message
     (let ((source (goal-source (message-source (event-data event)))))
       (when source
         (let ((current (goal-fold-state-goal state)))
           (when (or (null current)
                     (not (eq (%field current :phase) :active))
                     (not (equal (%field source :goal-id) (%field current :id)))
                     (not (eql (%field source :revision) (%field current :revision)))
                     (not (eql (%field source :round)
                               (1+ (goal-fold-state-rounds-started state))))
                     (> (%field source :round) (%field current :max-goal-rounds)))
             (error 'goal-fold-error
                    :message (format nil "goal round at session event ~a is not the next admitted round of the active goal"
                                     (event-seq event))))
           (setf (goal-fold-state-rounds-started state) (%field source :round))))))
  (values)))

(defun fold-goal (events)
  "Fold current durable goal state from a contiguous session event log.

Answers a fresh plist carrying `:GOAL', `:ROUNDS-STARTED', `:CREATED-AT',
`:UPDATED-AT', and `:LAST-REF' — each present only once the log established it.
Activation is process-local and deliberately absent."
  (let ((state (empty-goal-fold-state)))
    (loop for event across events
          do (apply-goal-event state event))
    (let ((goal (goal-fold-state-goal state))
          (last-ref (goal-fold-state-last-ref state)))
      (append
       (when goal (list :goal (copy-list goal)))
       (list :rounds-started (goal-fold-state-rounds-started state))
       (when (goal-fold-state-created-at state)
         (list :created-at (goal-fold-state-created-at state)))
       (when (goal-fold-state-updated-at state)
         (list :updated-at (goal-fold-state-updated-at state)))
       (when last-ref (list :last-ref (copy-list last-ref)))))))
