;;;; surface.lisp --- the ordered projection of message-producing events
;;;;
;;;; Port of packages/core/session/src/surface.ts.
;;;;
;;;; The append-only log stays the source of truth.  The surface is an ordered
;;;; view over the events that produce LLM messages: an event joins the tail, or
;;;; replaces a range of nodes already there (which is how a compaction rewrites
;;;; history).  Every derived message history comes from this view, so an event
;;;; that is message-producing but carries no marker would silently vanish — the
;;;; reason the marker is mandatory and checked at every boundary.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A projection is a plist, and its answer an alist
;;;;     `SessionMessageProjection' is `(:type :image/offload :project FN)';
;;;;     the map a projection returns is an alist of `(seq . message)' pairs,
;;;;     which preserves the entry order a JavaScript Map has.
;;;;   A projection list is a mutable cell
;;;;     `state.projections' and the manager's borrowed definitions are shared
;;;;     with the store, and a definition can be registered or removed while
;;;;     sessions that used it are alive.  A Common Lisp list cannot be extended
;;;;     at the tail in place, so the shared container is a PROJECTION-LIST: a
;;;;     struct holding an adjustable vector.  FOLD-SURFACE still takes a plain
;;;;     list, because a fold is complete when it is asked for.
;;;;   The node sequence may be relocated
;;;;     A JavaScript array is spliced and pushed in place.  Here the nodes are
;;;;     an adjustable vector, and `ADJUST-ARRAY' is free to answer a different
;;;;     vector, so every mutation stores the answer back.  Contents and the two
;;;;     generation counters are what a caller can rely on; the identity of the
;;;;     vector across a growing append is not.
;;;;   Empty content derives no message the same way, but does not throw
;;;;     `event.data.message.content.length' throws on a message with no
;;;;     content at all.  A validated event always has one; a raw one derives no
;;;;     message here instead, because `(length nil)' is 0.
;;;;   `Object.hasOwn' and `Object.keys' are plist key reads
;;;;     A stated key holding NIL is visible to `%STATED-KEY-P' where a value
;;;;     read is not, which is the distinction the original's own-key tests make.
;;;;   `structuredClone' is not needed here
;;;;     The original clones nothing in this file; it builds fresh objects.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; Borrowed message-projection definitions
;;; ---------------------------------------------------------------------------

(defstruct (projection-list (:constructor %make-projection-list ()))
  "A shared, mutable list of message-projection definitions.

Every session created by a store holds the same cell, so a definition registered
or removed later is visible to the sessions already alive — which is what the
original gets from sharing one JavaScript array, and what makes a session that
used a since-removed definition refuse further derivation instead of answering
from a cache the definition interpreted."
  (items (make-array 4 :adjustable t :fill-pointer 0)))

(defun make-projection-list (&optional projections)
  "Build a projection list holding PROJECTIONS, a plain list of definitions."
  (let ((list (%make-projection-list)))
    (dolist (projection projections) (projection-list-add list projection))
    list))

(defun projection-list-add (list projection)
  "Append PROJECTION to LIST and answer it."
  (setf (projection-list-items list)
        (%vector-push-extending (projection-list-items list) projection))
  projection)

(defun projection-list-remove (list projection)
  "Remove PROJECTION from LIST by identity, answering whether it was there."
  (let* ((items (projection-list-items list))
         (index (position projection items :test #'eq)))
    (when index
      (setf (projection-list-items list)
            ;; The replacement stays the shape PROJECTION-LIST-ADD can grow:
            ;; a simple vector would answer "not an array with a fill pointer"
            ;; on the next registration, so unregistering a projection would
            ;; break the following one (an HMR reload, say).
            (let ((kept (make-array (1- (length items))
                                    :adjustable t
                                    :fill-pointer (1- (length items)))))
              (loop for source from 0 below index
                    do (setf (aref kept source) (aref items source)))
              (loop for source from (1+ index) below (length items)
                    do (setf (aref kept (1- source)) (aref items source)))
              kept))
      t)))

(defun projection-list-find (list type)
  "The first definition in LIST that interprets TYPE, or NIL.

Matched by type rather than by identity, which is what makes a duplicate
registration refusable: two definitions for one event type would make the fold
depend on registration order."
  (find type (projection-list-items list)
        :key #'message-projection-type :test #'eq))

(defun %projection-list-member-p (list projection)
  "Whether LIST holds the exact PROJECTION object."
  (and (position projection (projection-list-items list) :test #'eq) t))

(defun projection-list-length (list)
  "How many definitions LIST holds."
  (length (projection-list-items list)))

(defun projection-list-empty-p (list)
  "Whether LIST holds no definitions."
  (zerop (length (projection-list-items list))))

(defun projection-list-values (list)
  "LIST's definitions as a fresh list."
  (coerce (projection-list-items list) 'list))

;;; ---------------------------------------------------------------------------
;;; Message projections and the context they read
;;; ---------------------------------------------------------------------------

(defun make-message-projection (type project)
  "Build one pure interpreter for the plugin-owned events of TYPE.

PROJECT is called with the candidate event and a projection context, and answers
an alist of `(seq . message)' pairs keyed by the original event sequences.  It
must validate the complete durable decision before returning anything, preserve
message identities, and publish immutable copies without mutating its input."
  (list :type type :project project))

(defun message-projection-p (value)
  "Whether VALUE is a message-projection definition."
  (and (consp value)
       (keywordp (getf value :type))
       (functionp (getf value :project))))

(defun message-projection-type (projection)
  "The event type PROJECTION interprets."
  (getf projection :type))

(defun message-projection-project (projection)
  "PROJECTION's interpreter function."
  (getf projection :project))

(defun projection-context-nodes (context)
  "The current message-producing event sequences, in model-visible order."
  (getf context :nodes))

(defun projection-context-events (context)
  "The contiguous event window the projection is reading.

Entries at or beyond the candidate's own sequence are not committed inputs."
  (getf context :events))

(defun projection-context-base-seq (context)
  "The absolute sequence number of the window's first event."
  (getf context :base-seq))

(defun projection-context-messages (context)
  "Previously projected messages, keyed by their original event sequences."
  (getf context :messages))

;;; ---------------------------------------------------------------------------
;;; What an event is on the surface
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +surface-event-types+ '(:system/message :user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types that produce an LLM message and may carry a surface operation.

Only these may appear on the surface, and only these may cite earlier events
through `sourceEventSeqs'.")

(defun surface-eligible-type-p (type)
  "Whether TYPE is one of the four message-producing event types."
  (and (member type +surface-event-types+) t))

(defun is-surface-event (event)
  "Whether EVENT is surface-eligible and carries its required marker.

A message-producing event without a marker never entered the surface, so it is
not one — which is what keeps a raw log record from being silently dropped from
the derivation."
  (and (surface-eligible-type-p (event-type event))
       (not (null (event-surface-op event)))))

(defun is-append-surface-event (event)
  "Whether EVENT entered the surface at its own log position.

These are the durable source material for a human transcript; a replacement copy
shadows conversation the model no longer sees but the user already did."
  (and (is-surface-event event)
       (eq (event-surface-op event) :append)))

(defun is-replacement-surface-event (event)
  "Whether EVENT shadowed an existing surface range instead of appending."
  (and (is-surface-event event)
       (not (eq (event-surface-op event) :append))))

(defun derive-event-message (event &optional projected-messages)
  "The LLM message EVENT derives to, or NIL when it produces none.

PROJECTED-MESSAGES is the projection map from the same log prefix's surface
fold, keyed by event sequence; without it this reads the event's own content.
NIL answers for a log-only event (a boundary, a failed attempt, an informational
record) and for an empty-content message — a `system/message' recording \"no
system prompt\", or an `assistant/message' that exists only to host a max-tokens
step's usage."
  (when projected-messages
    (multiple-value-bind (message present)
        (gethash (event-seq event) projected-messages)
      (when present (return-from derive-event-message message))))
  (case (event-type event)
    (:user/message (event-data event))
    ((:system/message :assistant/message)
     (let ((message (getf (event-data event) :message)))
       (if (zerop (length (eikonal.harness.native.llm:message-content message))) nil message)))
    (:tool/result (getf (event-data event) :message))
    (t nil)))

;;; ---------------------------------------------------------------------------
;;; Event-local payload validation
;;; ---------------------------------------------------------------------------

(defun %subject-text (subject)
  "SUBJECT as the string a condition carries.

The append path passes a thunk: formatting `session event TYPE at seq N' on every
append only to discard it on the normal path was measurable, so the thunk is
called only when a condition is actually signalled.  A string is passed through,
which is what every other caller supplies."
  (if (functionp subject) (funcall subject) subject))

(defun validate-session-event-data (event subject)
  "Reject noncanonical request-header fields and contradictory tool failures.

SUBJECT locates the event in the message: a string, or a thunk that builds one
for a caller on the hot path.  This does not validate complete event payloads or
embedded provider streams; it checks the two payload fields whose noncanonical
spellings would make two events that mean the same thing compare differently, or
make a failure look like a success."
  (let ((data (event-data event)))
    (case (event-type event)
      (:request/header
       (unless (%record-p data)
         (error 'event-data-not-record-error :subject (%subject-text subject)))
       (let ((header (getf data :header)))
         (unless (%record-p header)
           (error 'event-header-not-record-error :subject (%subject-text subject)))
         (when (%stated-key-p header :system)
           (error 'header-system-present-error :subject (%subject-text subject)))
         (let ((tools (getf header :tools)))
           (when (and (%array-p tools) (zerop (length tools)))
             (error 'header-empty-tools-error :subject (%subject-text subject))))
         (let ((defaults (getf header :adapter-defaults)))
           ;; An empty object is +EMPTY-OBJECT+ here, because an empty plist is
           ;; NIL and NIL is what false is spelled with.
           (when (or (eq defaults +empty-object+)
                     (and (%record-p defaults) (null (%plist-keys defaults))))
             (error 'header-empty-adapter-defaults-error
                    :subject (%subject-text subject))))))
      (:tool/result
       (unless (%record-p data)
         (error 'event-data-not-record-error :subject (%subject-text subject)))
       (when (%stated-key-p data :error)
         (let ((message (getf data :message)))
           ;; The native answer states the failure on the message itself.
           (unless (and (%record-p message)
                        (eq (eikonal.harness.native.llm:message-is-error message) t))
             (error 'tool-result-error-block-error
                    :subject (%subject-text subject)))))))))

;;; ---------------------------------------------------------------------------
;;; Event-local surface metadata
;;; ---------------------------------------------------------------------------

(defun surface-op-of (event)
  "EVENT's validated surface operation, or NIL for a log-only event.

An unrecognized event type carrying the `ignorable' marker keeps whatever
metadata it has: the marker says a reader may skip the record, and the metadata
is opaque to the core.  Every other metadata violation is refused here.

Both markers are read by KEY PRESENCE, not by value: the original's tests are
`raw.surfaceOp !== undefined' and `raw.sourceEventSeqs !== undefined', so an event
that states one as null carries metadata and is refused, while an event that omits
it does not.  Reading the value would collapse those two into one case, and the
collapsed reading is the permissive one — a log the original refuses would load."
  (let ((op (event-surface-op event))
        (op-stated (%stated-key-p event :surface-op))
        (sources-stated (%stated-key-p event :source-event-seqs)))
    (if (surface-eligible-type-p (event-type event))
        (progn
          (unless op-stated
            (error 'surface-marker-missing-error
                   :type (%type-name (event-type event))))
          (cond ((eq op :append) :append)
                ((consp op)
                 (if (replace-surface-op-p op)
                     op
                     (error 'surface-op-replace-invalid-error
                            :type (%type-name (event-type event)))))
                (t (error 'surface-op-invalid-error
                          :type (%type-name (event-type event))))))
        (progn
          (when (and (not (known-session-event-type-p (event-type event)))
                     (eq (event-ignorable event) t))
            (return-from surface-op-of nil))
          (when op-stated
            (error 'surface-not-eligible-error
                   :type (%type-name (event-type event))
                   :marker "surfaceOp"))
          (when sources-stated
            (error 'surface-not-eligible-error
                   :type (%type-name (event-type event))
                   :marker "sourceEventSeqs"))
          nil))))

(defun assert-source-event-references (event shadowed-seqs)
  "Validate the seqs EVENT cites against the log and the range it shadows.

SHADOWED-SEQS is empty for an event-local check and holds the surface nodes a
replacement removes for a fold-time one: a replacement must cite every node it
shadows, or a reader replaying the log would not know what it derived from.

A citation is read by key presence for the reason SURFACE-OP-OF's docstring
gives: a stated `null' is a citation the reader cannot follow, not an absent one."
  (let ((raw (event-source-event-seqs event))
        (stated (%stated-key-p event :source-event-seqs))
        (sources '())
        (non-earlier nil))
    (when (and (eq (event-type event) :assistant/message) stated)
      (error 'assistant-message-source-stream-error))
    (when stated
      (unless (%array-p raw)
        (error 'source-seqs-not-array-error :seq (event-seq event)))
      (when (zerop (length raw))
        (error 'source-seqs-empty-error))
      (loop for source across raw
            do (unless (%event-seq-p source)
                 (error 'source-seqs-not-safe-integers-error
                        :type (%type-name (event-type event))))
               (unless (member source sources)
                 (push source sources))
               (when (and (null non-earlier) (>= source (event-seq event)))
                 (setf non-earlier source)))
      (when (/= (length sources) (length raw))
        (error 'source-seqs-duplicate-error))
      (when non-earlier
        (error 'source-seqs-not-earlier-error
               :source non-earlier
               :seq (event-seq event))))
    (let ((missing (remove-if (lambda (seq) (member seq sources)) shadowed-seqs)))
      (when missing
        (error 'source-seqs-missing-shadowed-error :missing missing)))))

(defun validate-surface-metadata (event)
  "Validate EVENT's surface metadata without checking it against any log.

Answers the validated operation, or NIL for a log-only or unknown-ignorable
event.  Both replacement ends must reference earlier events, and the cited
source sequences must be a complete non-empty set of earlier positions."
  (let ((op (surface-op-of event)))
    (when (and op
               (not (eq op :append))
               (or (>= (surface-op-start-seq op) (event-seq event))
                   (>= (surface-op-end-seq op) (event-seq event))))
      (error 'replace-bounds-not-earlier-error :seq (event-seq event)))
    (when op (assert-source-event-references event '()))
    op))

;;; ---------------------------------------------------------------------------
;;; The fold state
;;; ---------------------------------------------------------------------------

(defstruct (surface-fold-state (:constructor %make-fold-state (&key projections)))
  "Mutable state shared by the complete and the incremental fold."
  (nodes (make-array 8 :adjustable t :fill-pointer 0))
  (replace-generation 0 :type fixnum)
  (content-generation 0 :type fixnum)
  (projected-messages (make-hash-table :test #'eql))
  (projections '()))

(defun %copy-table (table)
  "A fresh table holding the same entries as TABLE.

Stands in for `new Map(state.projectedMessages)', which is what keeps a fold
result detached from the fold that produced it."
  (let ((copy (make-hash-table :test (hash-table-test table)
                               :size (max 1 (hash-table-count table)))))
    (maphash (lambda (key value) (setf (gethash key copy) value)) table)
    copy))

(defun %nodes-splice (nodes start count item)
  "Replace COUNT entries at START with ITEM, answering the node sequence.

The answer may be a different vector: `ADJUST-ARRAY' is free to relocate, which a
JavaScript Array's `splice' never does.  See the file header."
  (let* ((old (coerce nodes 'list))
         (new (append (subseq old 0 start)
                      (list item)
                      (subseq old (+ start count)))))
    (let ((capacity (array-total-size nodes))
          (needed (length new)))
      (when (> needed capacity)
        (setf nodes (adjust-array nodes (max needed (* 2 (max 1 capacity))))))
      (setf (fill-pointer nodes) 0)
      (dolist (seq new) (vector-push seq nodes))
      nodes)))

(defun %plist-with (plist key value)
  "A copy of PLIST with KEY holding VALUE.

The copy is what makes the tool-result comparison below read two data records
that differ in exactly one field, without touching either."
  (let ((copy (copy-list plist)))
    (setf (getf copy key) value)
    copy))

(defun %events-at (events index)
  "The event at INDEX, or NIL when INDEX is outside EVENTS.

The original indexes a JavaScript array, which answers `undefined' for either
end; a Common Lisp vector signals, so the bound is tested here."
  (and (<= 0 index) (< index (length events)) (aref events index)))

(defun %replacement-range (state op)
  "Locate the surface range OP replaces, without mutating the fold state.

Answers three values: the start index, the end index, and the shadowed node
sequences in surface order."
  (let* ((nodes (surface-fold-state-nodes state))
         (start-seq (surface-op-start-seq op))
         (end-seq (surface-op-end-seq op))
         (start-idx (position start-seq nodes))
         (end-idx (position end-seq nodes)))
    (unless start-idx
      (error 'replace-seq-not-found-error :which "start" :seq start-seq))
    (unless end-idx
      (error 'replace-seq-not-found-error :which "end" :seq end-seq))
    (when (> start-idx end-idx)
      (error 'replace-range-reversed-error
             :start start-seq :start-index start-idx
             :end end-seq :end-index end-idx))
    (values start-idx
            end-idx
            (coerce (subseq nodes start-idx (1+ end-idx)) 'list))))

(defun %first-content-block (message)
  "MESSAGE's first content block, or NIL when it carries none.

A JavaScript `content[0]` answers undefined for an empty array, and this walks
the same ground without signalling: the durable schema permits a `tool/result'
whose message carries no block — only the failure-metadata rule constrains its
content — so a reader comparing two such events has to compare them rather than
fail on them."
  (let ((content (eikonal.harness.native.llm:message-content message)))
    (and (%array-p content) (plusp (length content)) (aref content 0))))

(defun assert-tool-result-rewrite (event shadowed-seqs events base-seq)
  "Restrict a tool-result replacement to the content of one current result.

A rewritten result may correct what the model sees and nothing else: the call it
corresponds to, the identity of the message, the turn, the step, and any tool
metadata must be byte-identical, or the log would carry two events that claim to
be the same call and disagree about which one it was."
  (unless (eq (event-type event) :tool/result) (return-from assert-tool-result-rewrite nil))
  (unless (= (length shadowed-seqs) 1)
    (error 'tool-rewrite-arity-error))
  (dolist (original-seq shadowed-seqs)
    (let ((original (%events-at events (- original-seq base-seq))))
      (unless (and original (eq (event-type original) :tool/result))
        (error 'tool-rewrite-target-error))
      (let* ((original-data (event-data original))
             (replacement-data (event-data event))
             (original-message (getf original-data :message))
             (replacement-message (getf replacement-data :message))
             (native (and (%record-p original-message)
                          (eq (getf original-message :role) :tool)))
             (original-rest
               (%plist-with
                original-data
                :message
                (if native
                    (%plist-with original-message :content nil)
                    (let ((result (%first-content-block original-message)))
                      (%plist-with original-message
                                   :content
                                   (vector (%plist-with result :content nil)))))))
             (replacement-rest
               (%plist-with
                replacement-data
                :message
                (if native
                    (%plist-with replacement-message :content nil)
                    (let ((result (%first-content-block replacement-message)))
                      (%plist-with replacement-message
                                   :content
                                   (vector (%plist-with result :content nil))))))))
        (unless (deep-equal-json original-rest replacement-rest)
          (error 'tool-rewrite-content-error))))))

(defun assert-system-head-rewrite (event state start-idx shadowed-seqs events base-seq)
  "Protect the system prompt at surface node 0.

A replacement covering node 0 while that node is a `system/message' must itself
be a `system/message' over exactly that node.  Later system nodes carry no
protection, and a compaction range may shadow them."
  (unless (zerop start-idx) (return-from assert-system-head-rewrite nil))
  (let ((head (%events-at events
                          (- (aref (surface-fold-state-nodes state) 0) base-seq))))
    (unless (and head (eq (event-type head) :system/message))
      (return-from assert-system-head-rewrite nil))
    (unless (and (eq (event-type event) :system/message)
                 (= (length shadowed-seqs) 1))
      (error 'system-head-rewrite-error))))

;;; ---------------------------------------------------------------------------
;;; Planning and committing one transition
;;; ---------------------------------------------------------------------------

(defun plan-surface-event (state event expected-seq events base-seq projections)
  "Validate EVENT at its replay boundary and prepare its atomic transition.

Answers a plan, or NIL for a log-only event.  Nothing is mutated: a failure here
leaves the fold state exactly as it was, which is what lets a rejected append
leave the surface untouched."
  (unless (eql (event-seq event) expected-seq)
    (error 'event-seq-not-contiguous-error
           :actual (event-seq event)
           :expected expected-seq))
  (let ((surface-op (validate-surface-metadata event))
        (projection (projection-list-find projections (event-type event))))
    (cond
      (projection
       (list :kind :project
             :projection projection
             :messages (funcall (message-projection-project projection)
                                event
                                (list :nodes (surface-fold-state-nodes state)
                                      :events events
                                      :base-seq base-seq
                                      :messages (surface-fold-state-projected-messages state)))))
      ((message-projection-event-type-p (event-type event))
       (error 'projection-required-error
              :type (%type-name (event-type event))))
      ((null surface-op) nil)
      ((eq surface-op :append) (list :kind :append :seq (event-seq event)))
      (t (multiple-value-bind (start-idx end-idx shadowed)
             (%replacement-range state surface-op)
           (assert-source-event-references event shadowed)
           (assert-tool-result-rewrite event shadowed events base-seq)
           (assert-system-head-rewrite event state start-idx shadowed events base-seq)
           (list :kind :replace
                 :seq (event-seq event)
                 :start (surface-op-start-seq surface-op)
                 :end (surface-op-end-seq surface-op)
                 :start-idx start-idx
                 :end-idx end-idx
                 :shadowed-seqs shadowed))))))

(defun apply-surface-plan (state plan)
  "Commit one previously validated transition.

Answers the replacement record when the transition replaced a range, and NIL
otherwise."
  (case (getf plan :kind)
    (:append
     (setf (surface-fold-state-nodes state)
           (%vector-push-extending (surface-fold-state-nodes state) (getf plan :seq))))
    (:replace
     (setf (surface-fold-state-nodes state)
           (%nodes-splice (surface-fold-state-nodes state)
                          (getf plan :start-idx)
                          (- (getf plan :end-idx) (getf plan :start-idx) -1)
                          (getf plan :seq)))
     (incf (surface-fold-state-replace-generation state))
     (incf (surface-fold-state-content-generation state)))
    (:project
     (dolist (entry (getf plan :messages))
       (setf (gethash (car entry) (surface-fold-state-projected-messages state))
             (cdr entry)))
     (pushnew (getf plan :projection) (surface-fold-state-projections state) :test #'eq)
     (incf (surface-fold-state-content-generation state)))
    (t nil))
  (when (eq (getf plan :kind) :replace)
    (list :seq (getf plan :seq)
          :start (getf plan :start)
          :end (getf plan :end)
          :shadowed-seqs (getf plan :shadowed-seqs))))

(defun apply-surface-event (state event expected-seq events base-seq projections)
  "Plan and commit EVENT, answering its replacement record when it replaced."
  (apply-surface-plan state
                      (plan-surface-event state event expected-seq
                                          events base-seq projections)))

;;; ---------------------------------------------------------------------------
;;; The complete fold
;;; ---------------------------------------------------------------------------

(defun fold-surface (events &optional projections)
  "Replay a complete session log through the canonical surface fold.

EVENTS is a vector of session events in contiguous sequence order, and
PROJECTIONS a list of interpreters for plugin-owned message changes; a required
definition that is missing makes the fold refuse rather than leave a message
change unapplied.  Answers a plist of `:NODES' (a fresh vector), `:REPLACEMENTS'
(in event order), and `:PROJECTED-MESSAGES' (a fresh table).  Mutating any of the
three does not reach the fold that produced it."
  (let ((state (%make-fold-state))
        (borrowed (make-projection-list projections))
        (replacements '()))
    (loop for index from 0 below (length events)
          do (let ((replacement (apply-surface-event state (aref events index) index
                                                     events 0 borrowed)))
               (when replacement (push replacement replacements))))
    (list :nodes (copy-seq (surface-fold-state-nodes state))
          :replacements (nreverse replacements)
          :projected-messages (%copy-table
                               (surface-fold-state-projected-messages state)))))

(defun surface-fold-nodes (result)
  "The current surface event sequences of a fold result, in model-visible order."
  (getf result :nodes))

(defun surface-fold-replacements (result)
  "The replacement operations a fold result observed, in event order."
  (getf result :replacements))

(defun surface-fold-projected-messages (result)
  "The projected messages a fold result holds, keyed by original event sequence."
  (getf result :projected-messages))

(defun surface-fold-replacement-seq (replacement)
  "The sequence number of the event that replaced a prior surface range."
  (getf replacement :seq))

(defun surface-fold-replacement-start (replacement)
  "The declared inclusive start sequence of the replaced range."
  (getf replacement :start))

(defun surface-fold-replacement-end (replacement)
  "The declared inclusive end sequence of the replaced range."
  (getf replacement :end))

(defun surface-fold-replacement-shadowed-seqs (replacement)
  "The surface entries the operation actually removed, in surface order."
  (getf replacement :shadowed-seqs))

;;; ---------------------------------------------------------------------------
;;; The incremental fold
;;; ---------------------------------------------------------------------------

(defclass surface-manager ()
  ((log :initarg :log :accessor surface-manager-log)
   (base-seq :initarg :base-seq :initform 0 :accessor surface-manager-base-seq)
   (projections :initarg :projections :accessor surface-manager-projections)
   (state :initform (%make-fold-state) :accessor surface-manager-state)
   (last-processed-seq :initform -1 :accessor surface-manager-last-processed-seq)
   (pending-event :initform nil :accessor surface-manager-pending-event)
   (pending-expected-seq :initform nil :accessor surface-manager-pending-expected-seq)
   (pending-plan :initform nil :accessor surface-manager-pending-plan))
  (:documentation
   "Incremental ordered surface view and append-boundary validator.

One instance owns the surface of one session.  A candidate is validated before it
enters the log, so a failure cannot partially mutate the surface, and the log's
tail is folded on demand rather than at append time.

LOG is the session's live event vector, which the session may replace when it
grows; the session stores the answer back here.  PROJECTIONS is the live
PROJECTION-LIST borrowed from the store: removing a definition that a cached
message was derived under makes further reads refuse, because the cache cannot
outlive the definitions that interpreted it."))

(defun make-surface-manager (log &optional (base-seq 0) (projections (make-projection-list)))
  "Build a surface view over LOG, whose first event is at absolute BASE-SEQ.

LOG may be a contiguous complete log or a loaded window; BASE-SEQ is what makes
the absolute sequence numbers of a window right, and a replacement reaching
before the window's head is refused rather than silently reinterpreted."
  (let ((manager (make-instance 'surface-manager
                                :log log
                                :base-seq base-seq
                                :projections projections)))
    (setf (surface-manager-last-processed-seq manager)
          (if (zerop base-seq) -1 (1- base-seq)))
    manager))

(defun %assert-projections (manager)
  "Refuse a read whose cached messages outlived the definitions behind them.

The pending candidate counts once it has entered the log, which is why the check
reads the log rather than trusting the pending plan."
  (let* ((state (surface-manager-state manager))
         (pending-plan (surface-manager-pending-plan manager))
         (pending-event (surface-manager-pending-event manager))
         (committed (and pending-event
                         (eq (%events-at (surface-manager-log manager)
                                         (- (surface-manager-pending-expected-seq manager)
                                            (surface-manager-base-seq manager)))
                             pending-event)))
         (required (if (and committed (eq (getf pending-plan :kind) :project))
                       (cons (getf pending-plan :projection)
                             (surface-fold-state-projections state))
                       (surface-fold-state-projections state))))
    (dolist (projection required)
      (unless (%projection-list-member-p (surface-manager-projections manager) projection)
        (error 'projection-removed-error
               :type (%type-name (message-projection-type projection)))))))

(defun %process-pending-delta (manager)
  "Fold every log entry appended since the last fold."
  (let* ((log (surface-manager-log manager))
         (base (surface-manager-base-seq manager))
         (tail (+ base (length log) -1)))
    (when (< (surface-manager-last-processed-seq manager) tail)
      (loop for seq from (1+ (surface-manager-last-processed-seq manager)) to tail
            do (let* ((event (aref log (- seq base)))
                      (pending-event (surface-manager-pending-event manager)))
                 (if (and pending-event
                          (eq pending-event event)
                          (eql (surface-manager-pending-expected-seq manager) seq))
                     (apply-surface-plan (surface-manager-state manager)
                                         (surface-manager-pending-plan manager))
                     (apply-surface-event (surface-manager-state manager) event seq
                                          log base
                                          (surface-manager-projections manager)))
                 (when (and (surface-manager-pending-event manager)
                            (<= (surface-manager-pending-expected-seq manager) seq))
                   (setf (surface-manager-pending-event manager) nil
                         (surface-manager-pending-expected-seq manager) nil
                         (surface-manager-pending-plan manager) nil))
                 (setf (surface-manager-last-processed-seq manager) seq))))))

(defun surface-manager-nodes (manager)
  "The current surface event sequences, in model-visible order.

The answer is the manager's own node vector, not a copy: it is what a caller
compares against a fold, and copying it on every read would make the comparison
cost more than the read."
  (%assert-projections manager)
  (%process-pending-delta manager)
  (surface-fold-state-nodes (surface-manager-state manager)))

(defun surface-manager-replace-generation (manager)
  "The monotonic count of committed positional replacements."
  (%assert-projections manager)
  (%process-pending-delta manager)
  (surface-fold-state-replace-generation (surface-manager-state manager)))

(defun surface-manager-content-generation (manager)
  "The monotonic count of committed replacements and plugin-owned message changes."
  (%assert-projections manager)
  (%process-pending-delta manager)
  (surface-fold-state-content-generation (surface-manager-state manager)))

(defun surface-manager-derive-event-message (manager event)
  "Project EVENT with every committed message projection applied.

The original durable event is unchanged; only its projection is."
  (%assert-projections manager)
  (%process-pending-delta manager)
  (derive-event-message event (surface-fold-state-projected-messages
                               (surface-manager-state manager))))

(defun surface-manager-validate-next (manager event)
  "Validate the next candidate without mutating the committed surface.

The candidate has not entered the log yet.  Its validated transition is held
until the exact event reaches the log, which is what makes the append boundary
atomic: a rejection here leaves nothing behind."
  (%assert-projections manager)
  (%process-pending-delta manager)
  (let ((expected (+ (surface-manager-base-seq manager)
                     (length (surface-manager-log manager)))))
    (let ((plan (plan-surface-event (surface-manager-state manager) event expected
                                    (surface-manager-log manager)
                                    (surface-manager-base-seq manager)
                                    (surface-manager-projections manager))))
      (setf (surface-manager-pending-event manager) event
            (surface-manager-pending-expected-seq manager) expected
            (surface-manager-pending-plan manager) plan))))
