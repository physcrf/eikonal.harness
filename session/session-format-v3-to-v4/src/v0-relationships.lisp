;;;; relationships.lisp --- cross-event relationship checks
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/relationships.ts.
;;;;
;;;; A released artifact is not just a bag of individually valid events: some
;;;; events answer to an earlier event, and a current Session can only be built
;;;; from an artifact whose cross-event links are intact.  This file walks the
;;;; event vector once, tracking the open turn and step, the advertised and
;;;; started tool calls, the compaction in progress, the PTC dispatch tree, the
;;;; retry chain, the commands in flight, and the current surface span, and it
;;;; refuses any event that does not fit the state it ought to find.
;;;;
;;;; The walk is one pass and mutable: every piece of state is a LET binding the
;;;; loop SETFs.  That mirrors the upstream's `let ... for` closely enough that
;;;; each branch reads almost line-for-line with its TypeScript original, which
;;;; is the point of a port rather than a rewrite.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords
;;;;     `event.type' is GETF :TYPE, `event.seq' is GETF :SEQ, and so on.  A
;;;;     surface operation that is `append' is the keyword :APPEND; a
;;;;     replacement is a plist with :START and :END.
;;;;   State records are plists
;;;;     `CompactionState', `PtcStart', and `ToolLifecycle' are plists rather
;;;;     than interfaces, so the walk reads and writes their members with GETF
;;;;     and (SETF GETF).
;;;;   Maps and sets are hash tables
;;;;     The upstream's `Map' and `Set' become EQUAL hash tables, except
;;;;     `commandRuns' which holds only keys and maps them to T.
;;;;   `deepEqualJson' keeps its name
;;;;     It is imported from EIKONAL.HARNESS.UTIL.VALUES under its original name.
;;;;   Extensions are a plist
;;;;     `ReleasedRelationshipExtensions' is a plist whose keys are
;;;;     :STEP-EVENTS (a list of event-type keywords),
;;;;     :PRESERVED-SOURCE-TITLE-REQUEST-TEXT, and
;;;;     :LEGACY-INTERRUPTED-TURN-RESTART.
;;;;   `JSON.stringify' is JSON-STRINGIFY
;;;;     The imported encoder renders a value exactly the way the upstream's
;;;;     `JSON.stringify' does, so the framed-title text and the retry-start key
;;;;     are built with it.
;;;;   A JSON array is a general vector, and an absent surface node is NIL
;;;;     `Array.isArray(x) ? x : []' admits a non-array as the empty set; a JSON
;;;;     array is a general vector here, so the guard is `%ARRAY-P' and anything
;;;;     else — a string, an absent member — reads as the empty set, exactly what
;;;;     the original makes of it.  A member the original walks without that guard
;;;;     — `messageSeqs' — is walked with `ACROSS', because `for ... of' would have
;;;;     walked a string the same way and a vector is what the member is.  And
;;;;     `surface.indexOf(x)' answers `-1' for a node the span does not hold where
;;;;     POSITION answers NIL, so the two ends are tested for absence before they
;;;;     are compared as numbers.
;;;;   A position the log does not hold is NIL
;;;;     `events[seq]' answers `undefined' for either end of a JavaScript array,
;;;;     so every link that names a position reads through %EVENT-AT: AREF would
;;;;     signal a bounds error where the refusal that names the link belongs.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

;;; ---------------------------------------------------------------------------
;;; The surface event types
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +surface-event-types+ '(:user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types that extend or replace the current surface span.")

;;; ---------------------------------------------------------------------------
;;; The compaction-start orphans
;;; ---------------------------------------------------------------------------

(defun %inherited-orphan-compaction-starts (events)
  "Answer the set of `compaction/start' sequence numbers a seed cut leaves open.

A `compaction/start' whose matching `compaction/end' sits beyond the inherited
cut belongs to the source lifecycle, not the current one; the current walk must
not let a turn boundary refuse to cross it."
  (let ((stale (make-hash-table :test #'eql))
        (open nil))
    (loop for event across events do
      (let ((type (getf event :type)))
        (cond
          ((eq type :compaction/start) (setf open (getf event :seq)))
          ((eq type :compaction/end) (setf open nil))
          ((eq type :session/end-seed)
           (when open (setf (gethash open stale) t))
           (setf open nil)))))
    stale))

;;; ---------------------------------------------------------------------------
;;; The retry chain
;;; ---------------------------------------------------------------------------

(defun %assert-retry-chain (retries data)
  "Refuse a retry that breaks the chain of scheduled attempts for one policy."
  (let ((prior nil))
    (loop for candidate in (reverse retries) do
      (let ((value (getf candidate :data)))
        (when (and (eql (getf value :turn) (getf data :turn))
                   (eql (getf value :step) (getf data :step))
                   (string= (getf value :provider) (getf data :provider))
                   (string= (getf value :policy-key) (getf data :policy-key)))
          (setf prior candidate)
          (return))))
    (let ((expected (1+ (if prior (getf (getf prior :data) :retry) 0))))
      (unless (eql (getf data :retry) expected)
        (error 'session-format-error
               :message (format nil "llm/retry must use retry ~d" expected))))
    (when prior
      (unless (string= (getf (getf prior :data) :retry-id) (getf data :retry-id))
        (error 'session-format-error
               :message "llm/retry must preserve retryId across one policy chain")))
    (when (null prior)
      (let ((retry-id (getf data :retry-id)))
        (loop for candidate in retries do
          (when (string= (getf (getf candidate :data) :retry-id) retry-id)
            (error 'session-format-error
                   :message (format nil "llm/retry reuses retryId ~a across policy chains"
                                    (json-stringify retry-id)))))))))

;;; ---------------------------------------------------------------------------
;;; The open-step guard
;;; ---------------------------------------------------------------------------

(defun %require-open-step (event data open-turn open-step)
  "Refuse an event that does not land inside the currently open step."
  (when (or (null open-turn)
            (null open-step)
            (not (eql (getf data :turn) open-turn))
            (not (eql (getf data :step) open-step)))
    (error 'session-format-error
           :message (format nil "~a does not match an open turn and step"
                            (%key-text (getf event :type))))))

;;; ---------------------------------------------------------------------------
;;; The unresolved-tool guard
;;; ---------------------------------------------------------------------------

(defun %assert-no-unresolved-tools (lifecycles boundary)
  "Refuse a turn or step boundary that leaves a tool lifecycle dangling."
  (loop for call-id being each hash-key of lifecycles do
    (error 'session-format-error
           :message (format nil "~a leaves unresolved tool call ~a" boundary call-id))))

;;; ---------------------------------------------------------------------------
;;; The exact TOOL_NOT_STARTED repair
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-not-started-text+ "The tool call was interrupted before the Harness recorded it as started. Retry it if it is still needed."
  :test #'equalp
  :documentation "The exact text a TOOL_NOT_STARTED repair block must carry.")

(defun %exact-tool-not-started-repair-p (event content error)
  "Answer whether a tool/result is the exact TOOL_NOT_STARTED repair pattern."
  (let* ((data (getf event :data))
         (message (getf data :message))
         (source (getf message :source))
         (call-id (getf source :call-id))
         (block (when (plusp (length content)) (aref content 0)))
         (repair-content (getf block :content)))
    (and (string= (getf error :name) "ToolNotStartedError")
         (string= (getf error :code) "TOOL_NOT_STARTED")
         (not (%member-present-p event :source-event-seqs))
         (string= (getf message :id)
                  (format nil "interrupted-tool-result-~a-~a" call-id (getf event :seq)))
         (eq (getf block :is-error) t)
         (eql (length repair-content) 1)
         (let ((repair-block (aref repair-content 0)))
           (and (eq (getf repair-block :type) :text)
                (string= (getf repair-block :text) +tool-not-started-text+))))))

;;; ---------------------------------------------------------------------------
;;; The surface span
;;; ---------------------------------------------------------------------------

(defun %apply-surface (surface event)
  "Apply one surface event to the current surface span and answer the new span."
  (let ((operation (getf event :surface-op)))
    (when (null operation)
      (error 'session-format-error
             :message (format nil "~a requires a surfaceOp marker"
                              (%key-text (getf event :type)))))
    (if (eq operation :append)
        (append surface (list (getf event :seq)))
        (let* ((start (position (getf operation :start) surface))
               (end (position (getf operation :end) surface)))
          ;; POSITION answers NIL for a node the span does not hold where the
          ;; original's `indexOf' answers -1, and either reading is refused here:
          ;; MINUSP of NIL would be a type error rather than this refusal.
          (when (or (null start) (null end) (< end start))
            (error 'session-format-error
                   :message (format nil "~a replacement range is not on the current surface"
                                    (%key-text (getf event :type)))))
          (let ((shadowed (subseq surface start (1+ end)))
                (sources (make-hash-table :test #'eql))
                (cited (getf event :source-event-seqs)))
            ;; The member is a JSON array, a general vector here; anything else —
            ;; including an absent member — is the empty set, which is what the
            ;; original's `Array.isArray' guard makes of it.
            (loop for seq across (if (%array-p cited) cited #())
                  do (setf (gethash seq sources) t))
            (dolist (seq shadowed)
              (unless (gethash seq sources)
                (error 'session-format-error
                       :message (format nil "~a replacement sourceEventSeqs omit a shadowed surface node"
                                        (%key-text (getf event :type))))))
            (nconc (subseq surface 0 start)
                   (list (getf event :seq))
                   (subseq surface (1+ end))))))))

;;; ---------------------------------------------------------------------------
;;; The bounded event read
;;; ---------------------------------------------------------------------------

(defun %event-at (events seq)
  "The event at SEQ, or NIL when SEQ is not a position in EVENTS.

`events[seq]' answers `undefined' for either end of a JavaScript array, and every
link a relationship check follows — a surface node, a retry's `previous', a
`command/done' source — reads through here so that a link the log does not hold is
the absent value the refusal names, rather than the bounds error AREF would raise."
  (and (integerp seq) (<= 0 seq) (< seq (length events)) (aref events seq)))

;;; ---------------------------------------------------------------------------
;;; The title sources
;;; ---------------------------------------------------------------------------

(defun %assert-title-sources (events event data validate-framed-text)
  "Refuse a session title that does not cite the human messages it summarises."
  (let ((seqs (getf data :message-seqs))
        (type (getf event :type))
        (seq (getf event :seq)))
    (when (eq type :session/title)
      (let ((title-source (released-v0-record (getf data :source)
                                              (format nil "session/title ~d source" seq))))
        ;; LENGTH of NIL is zero, so an absent member and an empty array read the
        ;; same way; the member is a vector, whose LENGTH is its element count.
        (unless (equal (zerop (length seqs)) (eq (getf title-source :kind) :user))
          (error 'session-format-error
                 :message (format nil "session/title ~d messageSeqs must be empty exactly for a user title" seq)))))
    (let ((selected nil))
      (loop for seq across seqs do
        (let ((source (%event-at events seq)))
          (unless (and source (eq (getf source :type) :user/message))
            (error 'session-format-error
                   :message (format nil "~a ~d messageSeqs must cite earlier human user/message events"
                                    (%key-text type) seq)))
          (let* ((source-data (released-v0-record (getf source :data)
                                                  (format nil "~a ~d data"
                                                          (getf source :type) seq)))
                 (message-source (released-v0-record (getf source-data :source)
                                                      (format nil "~a ~d source"
                                                              (getf source :type) seq))))
            (unless (eq (getf message-source :kind) :user)
              (error 'session-format-error
                     :message (format nil "~a ~d messageSeqs must cite earlier human user/message events"
                                      (%key-text type) seq)))
            (let ((content (getf source-data :content))
                  (texts nil))
              (loop for block across content do
                (when (and (eq (getf block :type) :text)
                           (stringp (getf block :text)))
                  (push (getf block :text) texts)))
              (push (list :seq seq :text (format nil "~{~a~^~%~}" (nreverse texts)))
                    selected)))))
      (setf selected (nreverse selected))
      (when (eq type :session/title-llm-request)
        (let* ((messages (getf data :messages))
               ;; SELECTED is accumulated as a list; the encoded text is
               ;; `JSON.stringify' of a JSON array, which is a general vector here,
               ;; and a list of plists would reach the writer as an object whose
               ;; first element is a key.
               (expected (format nil "Generate the session title from this JSON array of human messages:~%~a"
                                 (json-stringify (coerce selected 'vector))))
               (message (when (plusp (length messages)) (aref messages 0)))
               (content (getf message :content))
               (source (when message
                         (released-v0-record (getf message :source)
                                             "session/title-llm-request message source"))))
          (unless (and (eql (length messages) 1)
                       (eq (getf message :role) :user)
                       (eql (length content) 1)
                       (eq (getf source :kind) :plugin)
                       (string= (getf source :plugin) "dsh-session-title-llm"))
            (error 'session-format-error
                   :message "session/title-llm-request messages do not represent messageSeqs"))
          (let ((framed (aref content 0)))
            (when (or (null framed)
                      (not (eq (getf framed :type) :text))
                      (and validate-framed-text
                           (not (string= (getf framed :text) expected))))
              (error 'session-format-error
                     :message "session/title-llm-request messages do not represent messageSeqs")))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The compaction ownership and turn guards
;;; ---------------------------------------------------------------------------

(defun %assert-compaction-owner (open data type)
  "Refuse a compaction event whose owner does not match the open compaction."
  (when (or (null open)
            (not (string= (getf data :compaction-id) (getf open :id)))
            (not (equal (getf data :source-command-id) (getf open :source-command-id))))
    (error 'session-format-error
           :message (format nil "~a has no matching compaction/start" type))))

(defun %assert-compaction-turn (owner open-turn type)
  "Refuse a compaction event whose turn does not match the open turn.

OWNER is a turn number or JSON null, which the symbol NULL spells: a compaction
outside any turn records null, and then the walk must find no open turn either."
  (when (if (json-null-p owner)
            (not (null open-turn))
            (not (eql owner open-turn)))
    (error 'session-format-error
           :message (format nil "~a does not match the open turn" type))))

(defun %assert-current-surface-span (surface data type)
  "Refuse a compaction summary or prune whose shadowed range is not a surface span."
  (let* ((range (getf data :shadowed-range))
         (seqs (getf data :shadowed-seqs))
         (start (position (getf range :start) surface))
         (end (position (getf range :end) surface))
         ;; POSITION answers NIL for a node the span does not hold where the
         ;; original's `indexOf' answers -1, and a range with no span is the
         ;; refusal below rather than a comparison MINUSP cannot make.
         (expected (if (or (null start) (null end) (< end start))
                       nil
                       (subseq surface start (1+ end)))))
    (unless (and (eql (length expected) (length seqs))
                 (every #'eql expected seqs))
      (error 'session-format-error
             :message (format nil "~a shadowedSeqs do not name an exact current surface span" type)))))

;;; ---------------------------------------------------------------------------
;;; The main walk
;;; ---------------------------------------------------------------------------

(defun assert-released-artifact-relationships (artifact &optional extensions)
  "Validate the cross-event relationships of one released artifact.

EXTENSIONS is a plist of later-generation roles: :STEP-EVENTS (a list of
event-type keywords that must occur inside the current open step),
:PRESERVED-SOURCE-TITLE-REQUEST-TEXT, and :LEGACY-INTERRUPTED-TURN-RESTART."
  (let ((open-turn nil)
        (open-step nil)
        (open-step-provider nil)
        (next-turn 1)
        (next-step 1)
        (surface nil)
        (open-compaction nil)
        (stale-compaction-starts
          (%inherited-orphan-compaction-starts (getf artifact :events)))
        (retries nil)
        (retry-starts (make-hash-table :test #'equal))
        (ptc-roots (make-hash-table :test #'equal))
        (ptc-starts (make-hash-table :test #'equal))
        (tool-lifecycles (make-hash-table :test #'equal))
        (command-runs (make-hash-table :test #'equal))
        (events (getf artifact :events))
        (header (getf artifact :header))
        (inherited-event-count (getf artifact :inherited-event-count))
        (step-events (getf extensions :step-events)))
    (loop for event across events do
      ;; A released inventory entry this generation does not know, or an
      ;; extension step event, is skipped rather than ending the walk: the events
      ;; after it still have to satisfy their own rules.
      (block continue
      (let* ((type (getf event :type))
             (extension-step-event (and step-events (member type step-events :test #'eq))))
        (unless (or (released-v0-event-disposition type) extension-step-event)
          (return-from continue))
        (let ((data (released-v0-record (getf event :data)
                                        (format nil "~a ~a data" (%key-text type) (getf event :seq)))))
          (when (member type +surface-event-types+ :test #'eq)
            (setf surface (%apply-surface surface event)))
          (when (and (or (eq type :turn/start) (eq type :turn/end))
                     open-compaction
                     (not (gethash (getf open-compaction :start-seq) stale-compaction-starts)))
            (error 'session-format-error
                   :message (format nil "~a crosses an open compaction" (%key-text type))))
          (when extension-step-event
            ;; The per-event block is what is left, not the walk: an extension
            ;; step event is skipped exactly as a released event this generation
            ;; has no rules for is, and the events after it are still validated.
            (%require-open-step event data open-turn open-step)
            (return-from continue))
          (case type
            (:turn/start
             (let ((previous (when (plusp (getf event :seq))
                               (%event-at events (1- (getf event :seq))))))
               (when (and (eq (getf extensions :legacy-interrupted-turn-restart) t)
                          open-turn
                          (null open-step)
                          (eql (getf data :turn) (1+ open-turn))
                          (eql next-turn open-turn)
                          previous
                          (eq (getf previous :type) :agent/inbox/spliced))
                 (let ((splice (released-v0-record (getf previous :data)
                                                   (format nil "agent/inbox/spliced ~d data"
                                                           (getf previous :seq)))))
                   (when (and (eq (getf splice :target) :next-turn)
                              ;; `inserted' is a JSON array, which is a general
                              ;; vector here; a LIST test never holds one, so the
                              ;; legacy restart this allowance exists for would
                              ;; never be recognised.
                              (%array-p (getf splice :inserted))
                              (plusp (length (getf splice :inserted))))
                     (setf open-turn nil)
                     (incf next-turn)))))
             (when (or open-turn (not (eql (getf data :turn) next-turn)))
               (error 'session-format-error
                      :message (format nil "turn/start ~a does not open expected turn ~d"
                                       (json-stringify (getf data :turn)) next-turn)))
             (setf open-turn (getf data :turn))
             (setf open-step nil)
             (clrhash tool-lifecycles)
             (setf next-step 1))
            (:turn/end
             (unless (eql open-turn (getf data :turn))
               (error 'session-format-error
                      :message (format nil "turn/end ~a has no matching open turn"
                                       (json-stringify (getf data :turn)))))
             (%assert-no-unresolved-tools tool-lifecycles "turn/end")
             (when open-step
               (error 'session-format-error
                      :message (format nil "turn/end ~a crosses an open step"
                                       (json-stringify (getf data :turn)))))
             (setf open-turn nil)
             (incf next-turn))
            (:step/start
             (when (or (not (eql open-turn (getf data :turn)))
                       open-step
                       (not (eql (getf data :step) next-step)))
               (error 'session-format-error
                      :message "step/start does not match the open turn and next step"))
             (setf open-step (getf data :step)))
            (:step/end
             (%require-open-step event data open-turn open-step)
             (%assert-no-unresolved-tools tool-lifecycles "step/end")
             (clrhash tool-lifecycles)
             (setf open-step nil)
             (incf next-step))
            (:assistant/chunk
             (%require-open-step event data open-turn open-step))
            (:assistant/message
             (%require-open-step event data open-turn open-step)
             (let* ((message (released-v0-record (getf data :message)
                                                 (format nil "assistant/message ~d message"
                                                         (getf event :seq))))
                    (content (getf message :content)))
               (loop for block across content do
                 (block continue
                 (unless (eq (getf block :type) :tool-call)
                   (return-from continue))
                 (let ((call-id (getf block :id)))
                   (when (gethash call-id tool-lifecycles)
                     (error 'session-format-error
                            :message (format nil "assistant/message repeats advertised tool call ~a" call-id)))
                   (setf (gethash call-id tool-lifecycles)
                         (list :name (getf block :name)
                               :arguments (getf block :arguments)
                               :state :advertised)))))))
            (:tool/call
             (%require-open-step event data open-turn open-step)
             (let* ((call-id (getf data :call-id))
                    (lifecycle (gethash call-id tool-lifecycles)))
               (when (or (null lifecycle)
                         (not (eq (getf lifecycle :state) :advertised))
                         (not (string= (getf lifecycle :name) (getf data :name)))
                         (not (string= (getf lifecycle :arguments) (getf data :arguments))))
                 (error 'session-format-error
                        :message (format nil "tool/call ~a does not match one advertised tool call" call-id)))
               (setf (getf lifecycle :state) :started)))
            (:tool/result
             (if (eq (getf event :surface-op) :append)
                 (progn
                   (%require-open-step event data open-turn open-step)
                   (let* ((message (released-v0-record (getf data :message)
                                                       (format nil "tool/result ~d message"
                                                               (getf event :seq))))
                          (source (released-v0-record (getf message :source)
                                                      (format nil "tool/result ~d source"
                                                              (getf event :seq))))
                          (call-id (getf source :call-id))
                          (content (getf message :content))
                          (error-record (when (%member-present-p data :error)
                                          (released-v0-record (getf data :error)
                                                              (format nil "tool/result ~d error"
                                                                      (getf event :seq)))))
                          (lifecycle (gethash call-id tool-lifecycles)))
                     (when (null lifecycle)
                       (error 'session-format-error
                              :message (format nil "tool/result ~a has no advertised tool lifecycle" call-id)))
                     (when (and (eq (getf lifecycle :state) :advertised)
                                (not (%exact-tool-not-started-repair-p event content error-record)))
                       (error 'session-format-error
                              :message (format nil "tool/result ~a is not the exact TOOL_NOT_STARTED repair" call-id)))
                     (remhash call-id tool-lifecycles)))
                 (when (null open-turn)
                   (error 'session-format-error
                          :message "tool/result replacement is outside an open turn"))))
            (:request/header
             (when (null open-turn)
               (error 'session-format-error
                      :message (format nil "~a is outside an open turn" (%key-text type))))
             (setf open-step-provider
                   (getf (getf (getf data :header) :config) :provider)))
            (:request/context
             (when (null open-turn)
               (error 'session-format-error
                      :message (format nil "~a is outside an open turn" (%key-text type)))))
            ((:tool/code-dispatch-start :tool/code-dispatch)
             (when (null open-turn)
               (error 'session-format-error
                      :message (format nil "~a is outside an open turn" (%key-text type))))
             (let ((root (getf data :root-call-id))
                   (parent (getf data :parent-call-id))
                   (child (getf data :sub-call-id)))
               (let ((known (gethash child ptc-roots)))
                 (when (and known (not (string= known root)))
                   (error 'session-format-error
                          :message (format nil "~a changes its rootCallId" (%key-text type))))
                 (when (and (not (string= parent root))
                            (not (string= (gethash parent ptc-roots) root)))
                   (error 'session-format-error
                          :message (format nil "~a parentCallId does not belong to rootCallId" (%key-text type)))))
               (if (eq type :tool/code-dispatch-start)
                   (progn
                     (when (gethash child ptc-starts)
                       (error 'session-format-error
                              :message "tool/code-dispatch-start repeats subCallId"))
                     (setf (gethash child ptc-starts)
                           (list :root root :parent parent
                                 :name (getf data :name)
                                 :arguments (getf data :arguments)
                                 :settled nil)))
                   (let ((start (gethash child ptc-starts)))
                     (when (or (null start) (getf start :settled))
                       (error 'session-format-error
                              :message "tool/code-dispatch has no unique start"))
                     (when (or (not (string= (getf start :root) root))
                               (not (string= (getf start :parent) parent))
                               (not (string= (getf start :name) (getf data :name)))
                               (not (deep-equal-json (getf start :arguments) (getf data :arguments))))
                       (error 'session-format-error
                              :message "tool/code-dispatch does not match its start"))
                     (setf (getf start :settled) t)))
               (setf (gethash child ptc-roots) root)))
            (:llm/retry
             (when (or (not (eql open-turn (getf data :turn)))
                       (not (eql (getf data :step) (or open-step (1- next-step))))
                       (null open-turn))
               (error 'session-format-error
                      :message "llm/retry does not match the current turn and step"))
             (when (not (string= (getf data :provider) open-step-provider))
               (error 'session-format-error
                      :message "llm/retry provider does not match the open request/header"))
             (%assert-retry-chain retries data)
             (push event retries))
            (:llm/retry-started
             (let ((scheduled nil))
               (loop for candidate in retries do
                 (let ((prior (getf candidate :data)))
                   (when (and (string= (getf prior :retry-id) (getf data :retry-id))
                              (eql (getf prior :retry) (getf data :retry)))
                     (setf scheduled candidate)
                     (return))))
               (when (null scheduled)
                 (error 'session-format-error
                        :message "llm/retry-started pairs no prior scheduled attempt"))
               (let ((prior (getf scheduled :data)))
                 (when (or (not (eql (getf prior :turn) (getf data :turn)))
                           (not (eql (getf prior :step) (getf data :step))))
                   (error 'session-format-error
                          :message "llm/retry-started does not match its scheduled turn and step"))
                 (let ((key (format nil "~a~c~a"
                                    (json-stringify (getf data :retry-id))
                                    #\Nul
                                    (json-stringify (getf data :retry)))))
                   (when (gethash key retry-starts)
                     (error 'session-format-error
                            :message "llm/retry-started repeats one scheduled attempt"))
                   (setf (gethash key retry-starts) t)))))
            ((:session/title :session/title-llm-request)
             (%assert-title-sources events event data
                                    (not (eq (getf extensions :preserved-source-title-request-text) t))))
            (:command/run
             (let ((id (getf data :command-id)))
               (when (gethash id command-runs)
                 (error 'session-format-error
                        :message (format nil "command/run repeats commandId ~a" id)))
               (setf (gethash id command-runs) t)))
            (:command/done
             (let ((id (getf data :command-id)))
               (unless (gethash id command-runs)
                 (error 'session-format-error
                        :message (format nil "command/done ~a has no prior command/run" id)))
               (when (%member-present-p data :source-event-seq)
                 (let* ((source-seq (getf data :source-event-seq))
                        (source (%event-at events source-seq)))
                   (when (or (not (eq (getf data :kind) :success))
                             (eq (getf source :type) :command/run)
                             (eq (getf source :type) :command/done))
                     (error 'session-format-error
                            :message (format nil "command/done ~a has invalid sourceEventSeq" id)))))))
            (:session-log-deepseek/delivery-accepted
             (let* ((stated (getf data :session-format-version))
                    ;; The member is null in a v0 artifact, which `?? 0' reads
                    ;; as absent; JSON null is the symbol NULL here.
                    (accepted-version (if (json-null-p stated) 0 (or stated 0))))
               (when (eql accepted-version (getf header :version))
                 (let ((inherited (and (getf header :parent-session)
                                       (< (getf event :seq) inherited-event-count))))
                   (when (and (not inherited)
                              (not (string= (getf data :session-id) (getf header :id))))
                     (error 'session-format-error
                            :message "current-generation delivery marker names the wrong Session"))))))
            (:compaction/start
             (when open-compaction
               (error 'session-format-error
                      :message "compaction/start overlaps an open compaction"))
             (%assert-compaction-turn (getf data :turn) open-turn "compaction/start")
             (setf open-compaction
                   (list :id (getf data :compaction-id)
                         :source-command-id (when (%member-present-p data :source-command-id)
                                              (getf data :source-command-id))
                         :turn (getf data :turn)
                         :start-seq (getf event :seq)
                         :summarized nil)))
            (:compaction/summary
             (%assert-compaction-owner open-compaction data "compaction/summary")
             (%assert-compaction-turn (getf open-compaction :turn) open-turn "compaction/summary")
             (when (getf open-compaction :summarized)
               (error 'session-format-error
                      :message "compaction/summary repeats"))
             (%assert-current-surface-span surface data "compaction/summary")
             (setf (getf open-compaction :summarized) t))
            (:compaction/end
             (%assert-compaction-owner open-compaction data "compaction/end")
             (unless (equal (getf data :turn) (getf open-compaction :turn))
               (error 'session-format-error
                      :message "compaction/end changes its owner turn"))
             (%assert-compaction-turn (getf open-compaction :turn) open-turn "compaction/end")
             (when (and (not (%member-present-p data :error))
                        (not (getf open-compaction :summarized)))
               (error 'session-format-error
                      :message "successful compaction/end requires one summary"))
             (setf open-compaction nil))
            (:compaction/prune
             (%assert-current-surface-span surface data "compaction/prune"))
            (:user/message
             (let ((source (released-v0-record (getf data :source)
                                               (format nil "user/message ~d source" (getf event :seq)))))
               (when (and (not (eq (getf event :surface-op) :append))
                          (eq (getf source :kind) :plugin)
                          (string= (getf source :plugin) "compact"))
                 (%assert-compaction-owner open-compaction source
                                            (format nil "compaction checkpoint at seq ~d" (getf event :seq))))))
            (:session/end-seed
             (setf open-compaction nil))))))))
  nil)
