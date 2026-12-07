;;;; migration.lisp --- the adjacent v1-to-v2 migration
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/src/migration.ts.
;;;;
;;;; Released v1 recorded one top-level `assistant/chunk' event per streamed
;;;; delta.  Released v2 embeds the whole attempt inside one event instead: a
;;;; successful or failed attempt is an `assistant/attempt' carrying the compact
;;;; stream, and a committed message is an `assistant/message' whose `stream'
;;;; member is the same stream that produced it.  This migration consumes the
;;;; chunk events, accumulates them through the LLM package's own accumulator,
;;;; and emits one target event where v1 wrote a run of them.
;;;;
;;;; Two shapes of source reach the stage.  A directly decoded artifact (the
;;;; first and only edge into v2 of a stored v1 log) may still carry an unknown
;;;; top-level event, so the decoded stage first validates every known payload
;;;; the frozen inventory names; a transformed artifact came out of an earlier
;;;; edge and has already been validated.  Otherwise the two stages are one.
;;;;
;;;; The migration also performs the two historical repairs released v2 made:
;;;; a `user/message' whose goal source carried the goal state as text is split
;;;; into a `goal/change' event and a plugin-sourced message, and a `turn/start'
;;;; that resumes an interrupted turn after an `agent/inbox/spliced' is preceded
;;;; by a synthetic `turn/end'.  Finally, references from later events into the
;;;; consumed chunk sequence are remapped onto the target sequence numbers, and
;;;; a reference to a chunk that was consumed is refused.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords
;;;;     An event type is a keyword here, so a membership test is EQ and a
;;;;     `typeof … === "string"' guard becomes KEYWORDP; a `record' cast is
;;;;     %RECORD, which trusts its input exactly as the original's does.
;;;;   State and group records are plists
;;;;     `AttemptGroup', `StreamingAttempt', and `ReleasedV1ToV2State' are plists
;;;;     read and written with GETF, so the walk reads almost line-for-line with
;;;;     its TypeScript original.
;;;;   Maps are hash tables and flattened lists are vectors
;;;;     The sequence mapping is an EQL hash table.  A compact stream, an
;;;;     accumulation's spans, and a pending attempt's buffered tail are vectors
;;;;     with fill pointers rather than JavaScript arrays.
;;;;   A resident record grows by replacement, not in place
;;;;     A JavaScript array is mutable, so the original pushes into a packed
;;;;     record's `dt' or `texts' as fragments coalesce.  A Common Lisp vector
;;;;     cannot grow, so the coalescing branch rebuilds the record's vector and
;;;;     stores it back — the same record, the same members, a new vector.
;;;;   Dropping the accumulator is a SETF, not a DELETE
;;;;     `delete group.accumulator' becomes `(SETF (GETF group :ACCUMULATOR)
;;;;     NIL)'.  Nothing tests whether the member is present rather than NIL, so
;;;;     the two agree.
;;;;   A member name in a refusal is the log's spelling
;;;;     A rendered event type is the downcased keyword in quotes; a member name
;;;;     drawn from a plist is the released wire spelling, recovered from the
;;;;     kebab keyword by %MEMBER-NAME; a bare interpolation is %RENDER.  See
;;;;     `helpers.lisp'.

(in-package #:eikonal.harness.session.session-format-v1-to-v2)

;;; ---------------------------------------------------------------------------
;;; The frozen chunk envelope
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +chunk-event-required+ '(:type :seq :time :data)
  :test #'equalp
  :documentation "The members an `assistant/chunk' v1 row must carry.")

(alexandria:define-constant +chunk-event-optional+ '(:ignorable :source-event-seqs :surface-op)
  :test #'equalp
  :documentation "The members an `assistant/chunk' v1 row may add.")

(defparameter +chunk-event-keys+ (append +chunk-event-required+ +chunk-event-optional+)
  "Every member an `assistant/chunk' v1 row may carry.")

;;; ---------------------------------------------------------------------------
;;; The migration declaration
;;; ---------------------------------------------------------------------------

(defun %migrate-header (header)
  "Bump one validated released-v1 header to v2 without reading any event."
  (assert-released-v1-header header)
  (let ((copy (copy-list header)))
    (setf (getf copy :version) 2)
    copy))

(defparameter session-format-v1-to-v2
  (define-session-format-migration
   (make-session-format-migration
    :name "@deepseek-ai/dsh-session-format-v1-to-v2"
    :from-version 1
    :to-version 2
    :migrate-header #'%migrate-header
    :create-stage (lambda (input)
                    (if (eq (getf input :source-kind) :decoded)
                        (make-decoded-stage input)
                        (make-transformed-stage input)))
    :validate-target-header #'assert-released-v2-header))
  "Adjacent migration that embeds released-v1 Assistant chunks into v2 attempts.")

;;; ---------------------------------------------------------------------------
;;; The state
;;; ---------------------------------------------------------------------------

(defun legacy-turn-state ()
  "One fresh legacy turn tracker."
  (list :open-turn nil :open-step nil :previous nil))

(defun %initial-state (input)
  "Build the mutable state one stage starts from."
  (let ((source-header (getf input :source-header)))
    (list :source-header source-header
          :source-cut (session-format-count (getf input :source-inherited-event-count)
                                            "format v1 inherited event count")
          :mapping (make-hash-table :test #'eql)
          :legacy-turns (legacy-turn-state)
          :pending nil
          :target-seq 0
          :target-cut (if (eq (getf source-header :is-seeded) t) nil 0)
          :last-time (getf source-header :created-at))))

(defun make-transformed-stage (input)
  "Build the stage for an already-validated v1 source artifact."
  (assert-released-v1-header (getf input :source-header))
  (let ((state (%initial-state input)))
    (make-session-format-migration-stage
     :header-inherited-event-count (if (eq (getf (getf state :source-header) :is-seeded) t) nil 0)
     :transform-event (lambda (event context) (transform-released-event state event context))
     :transform-run (lambda (run context) (transform-released-run state run context))
     :finish (lambda (context) (finish-migration state context)))))

(defun make-decoded-stage (input)
  "Build the stage for a directly decoded v1 source artifact.

This is the transformed stage with one addition: a known top-level event is
validated against its frozen payload before it is transformed, because a decoded
source may still carry a payload the current builder would not accept."
  (assert-released-v1-header (getf input :source-header))
  (let ((state (%initial-state input)))
    (make-session-format-migration-stage
     :header-inherited-event-count (if (eq (getf (getf state :source-header) :is-seeded) t) nil 0)
     :transform-event (lambda (event context)
                        (when (and (not (eq (getf event :type) :assistant/chunk))
                                   (released-v0-event-disposition (getf event :type)))
                          (assert-released-event-payload event 1))
                        (transform-released-event state event context))
     :transform-run (lambda (run context) (transform-released-run state run context))
     :finish (lambda (context) (finish-migration state context)))))

;;; ---------------------------------------------------------------------------
;;; Small helpers
;;; ---------------------------------------------------------------------------

(defun %record (value)
  "VALUE as a JSON object, trusting its input as the original's cast does."
  value)

(defun %coordinate (value)
  "VALUE as a turn or step coordinate, trusting its input."
  value)

(defun %number-array (value)
  "VALUE as a sequence-number array, trusting its input."
  value)

(defun %refusal (message)
  "Signal one unsupported-migration refusal naming MESSAGE."
  (error 'session-format-unsupported-migration-error :message message))

(defun closes-attempt (event)
  "Whether EVENT ends the attempt its chunks belonged to."
  (member (getf event :type) '(:turn/end :step/end :llm/retry :llm/retry-started)
          :test #'eq))

;;; ---------------------------------------------------------------------------
;;; The chunk envelope
;;; ---------------------------------------------------------------------------

(defun assert-chunk-envelope (event)
  "Refuse an `assistant/chunk' row that carries a member outside its envelope."
  (let ((seq (%render (getf event :seq))))
    (let ((unexpected (loop for tail on event by #'cddr
                            for key = (car tail)
                            unless (member key +chunk-event-keys+ :test #'eq)
                              return key)))
      (when unexpected
        (%refusal (format nil "assistant/chunk ~a has unexpected member ~a"
                          seq (%member-name unexpected)))))
    (let ((missing (loop for key in +chunk-event-required+
                         unless (%member-present-p event key) return key)))
      (when missing
        (%refusal (format nil "assistant/chunk ~a lacks required member ~a"
                          seq (%member-name missing)))))
    (when (and (%member-present-p event :ignorable)
               (not (eq (getf event :ignorable) t)))
      (%refusal (format nil "assistant/chunk ~a ignorable must be true when present" seq))))
  nil)

(defun assert-source-delivery-marker (state event)
  "Refuse a current-generation delivery marker that names the wrong Session."
  (when (eq (getf event :type) :session-log-deepseek/delivery-accepted)
    (let* ((data (%record (getf event :data)))
           (source-header (getf state :source-header))
           (inherited (and (%member-present-p source-header :parent-session)
                           (< (getf event :seq) (getf state :source-cut)))))
      (when (and (eql (getf data :session-format-version) 1)
                 (not inherited)
                 (not (equal (getf data :session-id) (getf source-header :id))))
        (%refusal "current-generation delivery marker names the wrong Session"))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The legacy turn tracker
;;; ---------------------------------------------------------------------------

(defun legacy-interrupted-turn (state event)
  "The synthetic `turn/end' a bounded legacy next-turn resume needs, or NIL.

A `turn/start' that opens the turn after an open one, whose predecessor is an
`agent/inbox/spliced' that queued work for the next turn, is the retired pattern
for resuming an interrupted turn; v2 closes the prior turn first.  The payload is
read only once the type has admitted the event, so an event whose payload is the
empty object is never indexed."
  (when (eq (getf event :type) :turn/start)
    (when (and (getf state :open-turn)
               (null (getf state :open-step))
               (eql (%coordinate (getf (%record (getf event :data)) :turn))
                    (1+ (getf state :open-turn)))
               (eq (getf (getf state :previous) :type) :agent/inbox/spliced))
      (let ((splice (%record (getf (getf state :previous) :data))))
        (when (and (eq (getf splice :target) :next-turn)
                   (%array-p (getf splice :inserted))
                   (plusp (length (getf splice :inserted))))
          (list :type :turn/end
                :seq (getf event :seq)
                :time (getf event :time)
                :data (list :turn (getf state :open-turn)
                            :reason (list :kind :interrupted))))))))

(defun observe-legacy-turn (state event)
  "Fold EVENT into the open turn and step the tracker records."
  (let ((data (%record (getf event :data))))
    (cond
      ((eq (getf event :type) :turn/start)
       (setf (getf state :open-turn) (%coordinate (getf data :turn)))
       (setf (getf state :open-step) nil))
      ((eq (getf event :type) :turn/end)
       (setf (getf state :open-turn) nil)
       (setf (getf state :open-step) nil))
      ((eq (getf event :type) :step/start)
       (setf (getf state :open-step) (%coordinate (getf data :step))))
      ((eq (getf event :type) :step/end)
       (setf (getf state :open-step) nil)))
    (setf (getf state :previous) event))
  nil)

(defun split-legacy-goal-change (event)
  "Split a legacy goal mutation out of its preserved model-visible message.

Upstream the goal state was recorded inside the message text because the older
format had no member for it.  The answer is `(:change C :message M)' or NIL."
  (when (eq (getf event :type) :user/message)
    (let* ((data (%record (getf event :data)))
           (source (%record (getf data :source))))
      (when (and (eq (getf source :kind) :goal)
                 (%member-present-p source :change))
        (let ((message-data (copy-list data))
              (message (copy-list event)))
          (setf (getf message-data :source) (list :kind :plugin :plugin "goal"))
          (setf (getf message :data) message-data)
          (list :change (list :type :goal/change
                              :seq (getf event :seq)
                              :time (getf event :time)
                              :data (getf source :change))
                :message message))))))

;;; ---------------------------------------------------------------------------
;;; Attempt groups
;;; ---------------------------------------------------------------------------

(defun attempt-group (turn step)
  "One fresh attempt group at TURN and STEP."
  (list :turn turn
        :step step
        :spans (make-array 0 :adjustable t :fill-pointer 0)
        :stream (make-array 0 :adjustable t :fill-pointer 0)
        :accumulator nil
        :chunk-count 0
        :last-chunk-seq nil
        :last-chunk-time nil
        :terminal nil))

(defun record-chunk-span (group first-seq event-count last-time)
  "Fold one contiguous run of chunks into GROUP's spans and coordinates."
  (let ((spans (getf group :spans)))
    (let ((previous (when (plusp (length spans))
                      (aref spans (1- (length spans))))))
      (if (and previous
               (= (+ (getf previous :first-seq) (getf previous :event-count)) first-seq))
          (incf (getf previous :event-count) event-count)
          (vector-push-extend (list :first-seq first-seq :event-count event-count) spans))))
  (incf (getf group :chunk-count) event-count)
  (setf (getf group :last-chunk-seq) (+ first-seq event-count -1))
  (setf (getf group :last-chunk-time) last-time)
  nil)

(defun matches-chunk-sources (group sources)
  "Whether SOURCES is exactly GROUP's chunk sequence, in order."
  (when (/= (length sources) (getf group :chunk-count))
    (return-from matches-chunk-sources nil))
  (let ((index 0))
    (loop for span across (getf group :spans)
          do (dotimes (offset (getf span :event-count))
               (unless (eql (aref sources index) (+ (getf span :first-seq) offset))
                 (return-from matches-chunk-sources nil))
               (incf index)))
    t))

;;; ---------------------------------------------------------------------------
;;; The compact stream
;;; ---------------------------------------------------------------------------

(defun record-last-time (record)
  "The timestamp of one compact record's final member."
  (if (eq (getf record :type) :chunk)
      (getf record :time)
      (let ((time (getf record :time0)))
        (loop for gap across (getf record :dt) do (incf time gap))
        time)))

(defun mutable-record (record)
  "A copy of RECORD whose fragment vectors are the caller's own."
  (cond
    ((eq (getf record :type) :chunk) record)
    ((eq (getf record :type) :tool-call-chunks)
     (let ((copy (copy-list record)))
       (setf (getf copy :dt) (subseq (getf record :dt) 0))
       (setf (getf copy :args) (subseq (getf record :args) 0))
       copy))
    (t (let ((copy (copy-list record)))
         (setf (getf copy :dt) (subseq (getf record :dt) 0))
         (setf (getf copy :texts) (subseq (getf record :texts) 0))
         copy))))

(defun %push-record (group record last-time)
  "Append RECORD to GROUP's stream as a new entry."
  (vector-push-extend (list :record record :last-time last-time) (getf group :stream))
  nil)

(defun append-stream-record (group source last-time &optional (owned t))
  "Coalesce SOURCE into GROUP's last compatible packed record, or append it.

Two packed records of the same kind coalesce when their indexes and identifiers
agree and the gap between their first timestamps is a safe integer; a raw chunk
never coalesces."
  (let* ((stream (getf group :stream))
         (previous (when (plusp (length stream)) (aref stream (1- (length stream))))))
    (if (or (null previous)
            (eq (getf source :type) :chunk)
            (not (eq (getf (getf previous :record) :type) (getf source :type))))
        (%push-record group (if owned source (mutable-record source)) last-time)
        (let* ((target (getf previous :record))
               (gap (- (getf source :time0) (getf previous :last-time))))
          (when (or (not (eql (getf target :index) (getf source :index)))
                    (not (%safe-integer-p gap)))
            (return-from append-stream-record
              (%push-record group (if owned source (mutable-record source)) last-time)))
          (if (eq (getf source :type) :tool-call-chunks)
              (progn
                (when (or (not (equal (getf target :id) (getf source :id)))
                          (not (equal (getf target :name) (getf source :name))))
                  (return-from append-stream-record
                    (%push-record group (if owned source (mutable-record source)) last-time)))
                (setf (getf target :dt)
                      (concatenate 'vector (getf target :dt) (vector gap) (getf source :dt)))
                (setf (getf target :args)
                      (concatenate 'vector (getf target :args) (getf source :args))))
              (progn
                (setf (getf target :dt)
                      (concatenate 'vector (getf target :dt) (vector gap) (getf source :dt)))
                (setf (getf target :texts)
                      (concatenate 'vector (getf target :texts) (getf source :texts)))))
          (setf (getf previous :last-time) last-time)
          nil))))

(defun flush-accumulator (group)
  "Fold every pending accumulated record into GROUP's stream."
  (let ((accumulator (getf group :accumulator)))
    (when accumulator
      (loop for record across (accumulator-snapshot accumulator)
            do (append-stream-record group record (record-last-time record) nil))
      (setf (getf group :accumulator) nil)))
  nil)

(defun stream-of (group)
  "GROUP's compact stream, with any pending accumulated record flushed first."
  (flush-accumulator group)
  (map 'vector (lambda (entry) (getf entry :record)) (getf group :stream)))

;;; ---------------------------------------------------------------------------
;;; Emitting
;;; ---------------------------------------------------------------------------

(defun remap-payload-references (event mapping)
  "Remap the sequence numbers EVENT's payload cites, leaving everything else."
  (let* ((type (getf event :type))
         (seq (getf event :seq))
         (data (%record (getf event :data))))
    (case type
      (:command/done
       (if (not (%member-present-p data :source-event-seq))
           data
           (let ((copy (copy-list data)))
             (setf (getf copy :source-event-seq)
                   (map-one (%coordinate (getf data :source-event-seq)) mapping
                            (format nil "~a sourceEventSeq" (%event-label type seq))))
             copy)))
      ((:compaction/prune :compaction/summary)
       (let* ((range (%record (getf data :shadowed-range)))
              (copy (copy-list data)))
         (setf (getf copy :shadowed-range)
               (list :start (map-one (%coordinate (getf range :start)) mapping
                                     (format nil "~a shadowedRange start" (%event-label type seq)))
                     :end (map-one (%coordinate (getf range :end)) mapping
                                   (format nil "~a shadowedRange end" (%event-label type seq)))))
         (setf (getf copy :shadowed-seqs)
               (map-list (%number-array (getf data :shadowed-seqs)) mapping
                         (format nil "~a shadowedSeqs" (%event-label type seq))))
         copy))
      ((:session/title :session/title-llm-request)
       (let ((copy (copy-list data)))
         (setf (getf copy :message-seqs)
               (map-list (%number-array (getf data :message-seqs)) mapping
                         (format nil "~a messageSeqs" (%event-label type seq))))
         copy))
      (t data))))

(defun remap-references (source target-seq mapping)
  "Rewrite SOURCE's own sequence number and every reference it carries."
  (let* ((type (getf source :type))
         (seq (getf source :seq))
         (has-sources (%member-present-p source :source-event-seqs))
         (has-surface (%member-present-p source :surface-op))
         (operation (getf source :surface-op))
         (event (loop for (key value) on source by #'cddr
                      unless (member key '(:source-event-seqs :surface-op) :test #'eq)
                        append (list key value))))
    (when (and has-surface (not (eq operation :append)))
      (let ((replacement (%record operation)))
        (setf operation
              (list :op :replace
                    :start (map-one (%coordinate (getf replacement :start)) mapping
                                    (format nil "~a surface start" (%event-label type seq)))
                    :end (map-one (%coordinate (getf replacement :end)) mapping
                                  (format nil "~a surface end" (%event-label type seq)))))))
    (let ((copy (copy-list event)))
      (setf (getf copy :seq) target-seq)
      (setf (getf copy :data) (remap-payload-references source mapping))
      (append copy
              (when has-sources
                (list :source-event-seqs
                      (map-list (%number-array (getf source :source-event-seqs)) mapping
                                (format nil "~a sources" (%event-label type seq)))))
              (when has-surface
                (list :surface-op (if (eq operation :append) :append operation)))))))

(defun map-list (values mapping label)
  "Remap every sequence number in VALUES through MAPPING."
  (map 'vector (lambda (value) (map-one value mapping label)) values))

(defun map-one (value mapping label)
  "Remap one sequence number through MAPPING, or refuse a consumed reference."
  (multiple-value-bind (mapped present) (gethash value mapping)
    (unless present
      (%refusal (format nil "~a targets consumed assistant/chunk ~a"
                        label (%render value))))
    mapped))

(defun ensure-target-cut (state origin time type context)
  "Emit the inherited end-seed marker the target cut falls at, if it is due."
  (when (and (eq (getf (getf state :source-header) :is-seeded) t)
             (null (getf state :target-cut))
             (>= origin (getf state :source-cut)))
    (setf (getf state :target-cut) (getf state :target-seq))
    (unless (and (eql origin (getf state :source-cut)) (eq type :session/end-seed))
      (emit-event context (list :type :session/end-seed
                                :seq (getf state :target-seq)
                                :time time
                                :data (list :inherited t)))
      (incf (getf state :target-seq))))
  nil)

(defun emit-source (state event context)
  "Emit one surviving source event after remapping its references."
  (let ((source event))
    (when (and (eq (getf (getf state :source-header) :is-seeded) t)
               (eql (getf event :seq) (getf state :source-cut))
               (eq (getf event :type) :session/end-seed))
      (let ((copy (copy-list event)))
        (setf (getf copy :data) (list :inherited t))
        (setf source copy)))
    (ensure-target-cut state (getf event :seq) (getf event :time) (getf source :type) context)
    (setf (gethash (getf event :seq) (getf state :mapping)) (getf state :target-seq))
    (emit-event context (remap-references source (getf state :target-seq) (getf state :mapping)))
    (incf (getf state :target-seq)))
  nil)

(defun emit-generated (state origin event context)
  "Emit one generated target event, attributing any cut to ORIGIN."
  (ensure-target-cut state origin (getf event :time) (getf event :type) context)
  (emit-event context (remap-references event (getf state :target-seq) (getf state :mapping)))
  (incf (getf state :target-seq))
  nil)

;;; ---------------------------------------------------------------------------
;;; The attempt lifecycle
;;; ---------------------------------------------------------------------------

(defun flush-buffered (state pending context)
  "Emit the source events that arrived after PENDING's last chunk."
  (let ((buffered (getf pending :after-last-chunk)))
    (loop for event across buffered do (emit-source state event context))
    (setf (fill-pointer buffered) 0))
  nil)

(defun finish-attempt (state context)
  "Settle the pending attempt, if any, and clear it."
  (let ((pending (getf state :pending)))
    (when pending
      (let ((group (getf pending :group)))
        (emit-generated state (getf group :last-chunk-seq) (attempt-event group) context))
      (flush-buffered state pending context)
      (setf (getf state :pending) nil)))
  nil)

(defun attempt-event (group)
  "The `assistant/attempt' event one settled group stands for."
  (list :type :assistant/attempt
        :seq (getf group :last-chunk-seq)
        :time (getf group :last-chunk-time)
        :data (list :turn (getf group :turn)
                    :step (getf group :step)
                    :stream (stream-of group))))

(defun message-event (source group)
  "The committed message event, citing GROUP's embedded stream."
  (let ((event (loop for (key value) on source by #'cddr
                     unless (eq key :source-event-seqs) append (list key value))))
    (let ((data (copy-list (%record (getf source :data)))))
      (setf (getf data :stream) (stream-of group))
      (setf (getf event :data) data)
      event)))

(defun assert-attempt-cut (state group member)
  "Refuse a member that falls on the other side of the inherited cut."
  (let ((first (if (plusp (length (getf group :spans)))
                   (getf (aref (getf group :spans) 0) :first-seq)
                   member)))
    (when (not (eql (< first (getf state :source-cut))
                    (< member (getf state :source-cut))))
      (%refusal (format nil "inherited Session cut ~a splits one Assistant attempt"
                        (getf state :source-cut)))))
  nil)

(defun assert-attempt-range (state first last)
  "Refuse a packed run that straddles the inherited cut."
  (when (not (eql (< first (getf state :source-cut))
                   (< last (getf state :source-cut))))
    (%refusal (format nil "inherited Session cut ~a splits one Assistant attempt"
                      (getf state :source-cut))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Transforming one event
;;; ---------------------------------------------------------------------------

(defun transform-chunk (state event context)
  "Fold one `assistant/chunk' event into the pending attempt."
  (let* ((data (%record (getf event :data)))
         (turn (%coordinate (getf data :turn)))
         (step (%coordinate (getf data :step)))
         (chunk (%record (getf data :chunk))))
    (let ((pending (getf state :pending)))
      (cond
        ((and pending
              (or (getf (getf pending :group) :terminal)
                  (/= (getf (getf pending :group) :turn) turn)
                  (/= (getf (getf pending :group) :step) step)))
         (finish-attempt state context))
        (pending (flush-buffered state pending context))))
    (unless (getf state :pending)
      (setf (getf state :pending)
            (list :group (attempt-group turn step)
                  :after-last-chunk (make-array 0 :adjustable t :fill-pointer 0))))
    (let ((group (getf (getf state :pending) :group)))
      (assert-attempt-cut state group (getf event :seq))
      (unless (getf group :accumulator)
        (setf (getf group :accumulator) (make-assistant-stream-accumulator)))
      (accumulator-push (getf group :accumulator)
                        (list :time (getf event :time) :chunk (getf data :chunk)))
      (record-chunk-span group (getf event :seq) 1 (getf event :time))
      (when (eq (getf chunk :type) :finish)
        (setf (getf group :terminal) t))))
  nil)

(defun transform-message (state event context)
  "Turn one `assistant/message' event into a committed v2 surface event."
  (let* ((data (%record (getf event :data)))
         (turn (%coordinate (getf data :turn)))
         (step (%coordinate (getf data :step)))
         (sources (getf event :source-event-seqs))
         (pending (getf state :pending)))
    (cond
      ((and pending
            (or (/= (getf (getf pending :group) :turn) turn)
                (/= (getf (getf pending :group) :step) step)))
       (finish-attempt state context)
       (emit-source state (message-event event (attempt-group turn step)) context))
      ((not (%array-p sources))
       (when pending
         (%refusal (format nil "assistant/message ~a does not cite its complete v1 chunk attempt"
                           (%render (getf event :seq)))))
       (emit-source state (message-event event (attempt-group turn step)) context))
      ((zerop (length sources))
       (finish-attempt state context)
       (emit-source state (message-event event (attempt-group turn step)) context))
      ((or (null pending)
           (not (matches-chunk-sources (getf pending :group) sources)))
       (%refusal (format nil "assistant/message ~a chunk references are not one complete ordered attempt"
                         (%render (getf event :seq)))))
      (t
       (let ((group (getf pending :group)))
         (assert-attempt-cut state group (getf event :seq))
         (setf (getf group :terminal) t)
         (flush-buffered state pending context)
         (emit-source state (message-event event group) context)
         (setf (getf state :pending) nil)))))
  nil)

(defun transform-released-event (state event context)
  "Transform one released-v1 source event into zero or more v2 target events."
  (when (eq (getf event :type) :assistant/chunk)
    (assert-chunk-envelope event))
  (unless (released-v0-event-disposition (getf event :type))
    (%refusal (format nil "format v1 contains unknown event type ~a at seq ~a"
                      (%key-text (getf event :type)) (%render (getf event :seq)))))
  (let* ((legacy (getf state :legacy-turns))
         (interrupted (legacy-interrupted-turn legacy event)))
    (when (and (eq (getf event :type) :turn/start)
               (getf legacy :open-turn)
               (null interrupted))
      (%refusal (format nil "turn/start ~a does not close the prior turn"
                        (%key-text (getf (%record (getf event :data)) :turn)))))
    (assert-source-delivery-marker state event)
    (observe-legacy-turn legacy event)
    (setf (getf state :last-time) (getf event :time))
    (when interrupted
      (finish-attempt state context)
      (emit-generated state (getf event :seq) interrupted context))
    (let ((legacy-goal (split-legacy-goal-change event)))
      (when legacy-goal
        (emit-generated state (getf event :seq) (getf legacy-goal :change) context)
        (emit-source state (getf legacy-goal :message) context)
        (return-from transform-released-event nil)))
    (cond
      ((eq (getf event :type) :assistant/chunk)
       (transform-chunk state event context))
      ((eq (getf event :type) :assistant/message)
       (transform-message state event context))
      ((closes-attempt event)
       (finish-attempt state context)
       (emit-source state event context))
      ((getf state :pending)
       (vector-push-extend event (getf (getf state :pending) :after-last-chunk)))
      (t (emit-source state event context))))
  nil)

(defun transform-released-run (state run context)
  "Transform one compact source run, consuming a released packed run directly."
  (unless (is-released-assistant-chunk-run run)
    (map nil (lambda (event) (transform-released-event state event context))
         (funcall (session-format-event-run-expand run)))
    (return-from transform-released-run nil))
  (setf (getf (getf state :legacy-turns) :previous) nil)
  (setf (getf state :last-time) (released-assistant-chunk-run-last-time run))
  (let ((pending (getf state :pending)))
    (cond
      ((and pending
            (or (getf (getf pending :group) :terminal)
                (/= (getf (getf pending :group) :turn) (released-assistant-chunk-run-turn run))
                (/= (getf (getf pending :group) :step) (released-assistant-chunk-run-step run))))
       (finish-attempt state context))
      (pending (flush-buffered state pending context))))
  (unless (getf state :pending)
    (setf (getf state :pending)
          (list :group (attempt-group (released-assistant-chunk-run-turn run)
                                      (released-assistant-chunk-run-step run))
                :after-last-chunk (make-array 0 :adjustable t :fill-pointer 0))))
  (assert-attempt-range state (session-format-event-run-first-seq run)
                        (released-assistant-chunk-run-last-seq run))
  (let ((group (getf (getf state :pending) :group)))
    (flush-accumulator group)
    (append-stream-record group (released-assistant-chunk-run-stream run)
                          (released-assistant-chunk-run-last-time run))
    (record-chunk-span group (session-format-event-run-first-seq run)
                       (session-format-event-run-event-count run)
                       (released-assistant-chunk-run-last-time run)))
  nil)

(defun finish-migration (state context)
  "Settle the pending attempt, close an open seed, and answer the target cut."
  (finish-attempt state context)
  (when (and (eq (getf (getf state :source-header) :is-seeded) t)
             (null (getf state :target-cut)))
    (setf (getf state :target-cut) (getf state :target-seq))
    (emit-event context (list :type :session/end-seed
                              :seq (getf state :target-seq)
                              :time (getf state :last-time)
                              :data (list :inherited t)))
    (incf (getf state :target-seq)))
  (getf state :target-cut))
