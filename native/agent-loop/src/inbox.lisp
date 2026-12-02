;;;; inbox.lisp --- driver-owned durable pending-work projection and command facade
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/inbox.ts).
;;;;
;;;; The session log is the store: pending input lives in `agent/inbox/spliced'
;;;; events, the standard projection folds them back into the two lists, and every
;;;; mutation is durably recorded before it is observable.  A cancellation is
;;;; therefore readable after the fact — the `spliced' record is the only account
;;;; of input a cancellation took before any turn could open over it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The state holds vectors, not lists
;;;;     `UserMessage[]' is a JSON array, and this port's array is a general
;;;;     vector.  A list would be read as an object by the lossless-JSON walk and
;;;;     the whole state refused; the projection's own persisted value must
;;;;     round-trip, so every list the original splices is a vector here.
;;;;
;;;;   The state schema is a SCHEMASTERY object
;;;;     `inboxProjectionSchema' was a zod object; the port's state schemas are
;;;;     SCHEMASTERY schemas (the `sandbox-policy' mode union is the precedent),
;;;;     called as `(funcall schema value)' and signalling on a mismatch.  It is
;;;;     the wire-view schema too, because the wire value IS the fold state.
;;;;
;;;;   The splice event's `:TARGET' is a keyword
;;;;     Every closed union tag in this port is a keyword — `case' dispatches by
;;;;     EQL and the JSON writer spells one as its name — so `"next-turn"' and
;;;;     `"next-step"' are `:NEXT-TURN' and `:NEXT-STEP' in memory and on the wire
;;;;     respectively, exactly as `sandbox/mode''s `:MODE' is.
;;;;
;;;;   The class is a subclass of the agent package's own contract
;;;;     `ReactLoopInbox implements InboxContract' is `REACT-LOOP-INBOX' extending
;;;;     `EIKONAL.HARNESS.CORE.AGENT:INBOX'.  The base class holds the two lists as slots for a
;;;;     static implementation; this one answers them from the live projection
;;;;     instead, so the two readers are specialized rather than stored.
;;;;
;;;;   `hasPending' and `claim' are declared here
;;;;     The base contract does not carry them — nothing implemented an Inbox when
;;;;     that package landed — so the two the driver needs are declared in this
;;;;     package, named after the contract they belong to.
;;;;
;;;;   The numeric guards are gone
;;;;     `Number.isSafeInteger' and the `Number.isNaN' arms exist for JavaScript
;;;;     arithmetic.  Every index and count here comes from the log or from a
;;;;     caller's own integer, so the truncation-and-clamp is what remains.
;;;;
;;;;   The deprecation wrapper keeps its cause as a reader
;;;;     The original wraps a thrown fold error with `{ cause }' and renders it
;;;;     into the replacement message.  The message still names the seq, and the
;;;;     original refusal is kept on the condition rather than only as text.

(in-package #:eikonal.harness.native.agent-loop)

(alexandria:define-constant +inbox-projection-key+ "inbox"
  :test #'equalp
  :documentation "The projection key: the object key this unit's served value carries.")

;;; ---------------------------------------------------------------------------
;;; The standard fold
;;; ---------------------------------------------------------------------------

(defparameter +inbox-state-schema+
  (schemastery:schema-object
   (list :next-turn (schemastery:schema-array (schemastery:schema-any))
         :next-step (schemastery:schema-array (schemastery:schema-any))))
  "The pending-input state, and its own wire value.

Only the two lists are known here: a message is whatever a producer put in the
log, and the fold does not re-judge it.")

(defun %inbox-assert-unique (messages)
  "Refuse MESSAGES when one identity is pending twice."
  (let ((seen (make-hash-table :test 'equal)))
    (loop for message across messages
          for id = (message-id message)
          do (when (gethash id seen)
               (error 'duplicate-pending-message-error :id id))
             (setf (gethash id seen) t))))

(defun %splice-vector (vector start delete-count inserted)
  "VECTOR with INSERTED in place of the DELETE-COUNT elements at START."
  (let ((out (make-array 0 :adjustable t :fill-pointer 0)))
    (loop for index below start
          do (vector-push-extend (aref vector index) out))
    (loop for message across (coerce inserted 'vector)
          do (vector-push-extend message out))
    (loop for index from (+ start delete-count) below (length vector)
          do (vector-push-extend (aref vector index) out))
    (coerce out 'vector)))

(defun %splice-state (state splice)
  "STATE advanced by one reconstruction splice, or an error when it is invalid."
  (let* ((target (getf splice :target))
         (inbox (getf state target))
         (start (getf splice :start))
         (removed-count (or (getf splice :removed-count) 0)))
    (unless (and (member target '(:next-turn :next-step))
                 (integerp start) (not (minusp start)) (<= start (length inbox))
                 (integerp removed-count) (not (minusp removed-count))
                 (<= (+ start removed-count) (length inbox)))
      (error 'invalid-inbox-splice-error))
    (let ((next (%splice-vector inbox start removed-count (getf splice :inserted))))
      (%inbox-assert-unique (if (eq target :next-turn)
                                (concatenate 'vector next (getf state :next-step))
                                (concatenate 'vector (getf state :next-turn) next)))
      (if (eq target :next-turn)
          (list :next-turn next :next-step (getf state :next-step))
          (list :next-turn (getf state :next-turn) :next-step next)))))

(defun %inbox-apply (state event)
  "The standard fold: reconstruct pending input, refusing invalid splice history."
  (let ((event (decode-event event)))
    (if (eq (event-type event) :agent/inbox/spliced)
      (handler-case (%splice-state state (event-data event))
          (error (condition)
            (error 'invalid-persisted-splice-error
                   :seq (event-seq event) :cause condition)))
        state)))

(defparameter +inbox-projection-definition+
  (make-projection-definition
   :key "inbox"
   :state-schema +inbox-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :next-turn (vector) :next-step (vector)))
   :apply #'%inbox-apply
   ;; The wire value is the fold state itself: every pending message already
   ;; round-trips the session log as lossless JSON.
   :wire-view-schema +inbox-state-schema+
   :wire-view #'identity
   :state-version 1)
  "The standard fold that reconstructs pending input and rejects invalid durable
splice history.")

;;; ---------------------------------------------------------------------------
;;; The command facade
;;; ---------------------------------------------------------------------------

(defclass react-loop-inbox (inbox)
  ((projections :initarg :projections :reader %inbox-projections)
   (session :initarg :session :reader %inbox-session)
   (dispatch :initarg :dispatch :reader %inbox-dispatch))
  (:documentation
   "Driver-owned durable Inbox over one session's log.

The base class's two slots go unused: this implementation's lists come from the
projection registry on every read, so a reader and a writer can never disagree
about what is pending."))

(defun make-react-loop-inbox (projections session dispatch)
  "One inbox over SESSION, driven by the projection registry and DISPATCH."
  (make-instance 'react-loop-inbox
                 :projections projections :session session :dispatch dispatch))

(defvar *inbox-projection-handle* nil
  "The registry and retained reader for the inbox unit, as a cons.

The unit is registered once per loop, but an inbox is built per Agent and a
handle folds any Session's log, so one reader serves every inbox of THAT loop.
The pair is (REGISTRY . HANDLE); an inbox whose registry is a different instance
falls back to the registry read, which is what keeps an unregistered unit loud.")

(defun inbox-current (box)
  "The current durable projection state BOX reads.

Signals when the standard inbox projection is not registered for the session,
which is what the original's `undefined' check turns into."
  (multiple-value-bind (state present)
      (if (and *inbox-projection-handle*
               (eq (car *inbox-projection-handle*) (%inbox-projections box)))
          (values (projection-handle-state-of (cdr *inbox-projection-handle*)
                                              (%inbox-session box))
                  t)
          (session-projection-registry-state-of (%inbox-projections box)
                                                (%inbox-session box)
                                                +inbox-projection-key+))
    (unless present
      (error 'inactive-inbox-error
             :session-id (session-id (%inbox-session box))))
    state))

(defmethod inbox-next-turn ((box react-loop-inbox))
  "Prompts awaiting individual turns."
  (getf (inbox-current box) :next-turn))

(defmethod inbox-next-step ((box react-loop-inbox))
  "Input awaiting the next step boundary."
  (getf (inbox-current box) :next-step))

(defgeneric inbox-has-pending-p (box)
  (:documentation "Whether either pending-message list contains work."))

(defmethod inbox-has-pending-p ((box react-loop-inbox))
  (let ((state (inbox-current box)))
    (or (plusp (length (getf state :next-turn)))
        (plusp (length (getf state :next-step))))))

(defmethod inbox-clear ((box react-loop-inbox))
  "Durably cancel all pending input, clearing next-step before next-turn."
  (inbox-splice box :next-step 0 (length (inbox-next-step box)) (vector))
  (inbox-splice box :next-turn 0 (length (inbox-next-turn box)) (vector))
  nil)

(defgeneric inbox-claim (box target turn)
  (:documentation
   "Remove and answer the complete batch proposed for one step.

TARGET says whether this boundary also consumes one queued turn, and TURN is the
turn that will own the claimed batch.  The answer is next-step input followed by
the queued turn, when requested."))

(defmethod inbox-claim ((box react-loop-inbox) target turn)
  (let ((claimed (%inbox-mutate box :next-step 0 (length (inbox-next-step box)) (vector) nil)))
    (when (eq target :next-turn)
      (setf claimed (concatenate 'vector claimed
                                 (%inbox-mutate box :next-turn 0 1 (vector) nil))))
    (loop for message across claimed
          do (agent-dispatch-emit (%inbox-dispatch box) :agent/inbox/claimed
                                  (list :message message :turn turn)))
    claimed))

(defmethod inbox-append ((box react-loop-inbox) target message)
  "Append MESSAGE to the pending list TARGET names."
  (inbox-splice box target (length (getf (inbox-current box) target)) 0 (vector message))
  nil)

(defmethod inbox-prepend ((box react-loop-inbox) target message)
  "Prepend MESSAGE to the pending list TARGET names."
  (inbox-splice box target 0 0 (vector message))
  nil)

(defmethod inbox-replace ((box react-loop-inbox) id new-message)
  "Replace one pending message in place, answering whether it was still pending."
  (let ((location (%inbox-locate box id)))
    (if (null location)
        nil
        (progn (inbox-splice box (getf location :target) (getf location :index)
                             1 (vector new-message))
               t))))

(defmethod inbox-remove ((box react-loop-inbox) id)
  "Remove one pending message, answering whether it was still pending."
  (let ((location (%inbox-locate box id)))
    (if (null location)
        nil
        (progn (inbox-splice box (getf location :target) (getf location :index) 1 (vector))
               t))))

(defmethod inbox-splice ((box react-loop-inbox) target start delete-count inserted)
  "Apply standard splice semantics and durably record the normalized result."
  (%inbox-mutate box target start delete-count inserted t))

(defun %inbox-locate (box id)
  "Locate one pending identity across both owned lists."
  (let ((state (inbox-current box)))
    (dolist (target '(:next-turn :next-step))
      (let ((index (position id (getf state target) :key #'message-id :test #'equal)))
        (when index (return (list :target target :index index)))))))

(defun %inbox-mutate (box target start delete-count inserted discard-removed)
  "Commit one normalized mutation and publish its live events.

START and DELETE-COUNT take the original's splice arithmetic: a negative start
counts back from the end and every bound is clamped to the list.  DISCARD-REMOVED
distinguishes a caller's cancellation (which announces each removed message) from
a claim (which does not)."
  (let* ((inserted (map 'vector #'encode-message inserted))
         (state (inbox-current box))
         (target-list (getf state target))
         (offset (truncate start))
         (actual-start (if (minusp offset)
                           (max (+ (length target-list) offset) 0)
                           (min offset (length target-list))))
         (actual-delete (min (max (truncate delete-count) 0)
                             (- (length target-list) actual-start))))
    (if (and (zerop actual-delete) (zerop (length inserted)))
        (vector)
        (let* ((candidate (%splice-vector target-list actual-start actual-delete inserted)))
          (%inbox-assert-unique (if (eq target :next-turn)
                                    (concatenate 'vector candidate (getf state :next-step))
                                    (concatenate 'vector (getf state :next-turn) candidate)))
          (let* ((outcome (if (and discard-removed (plusp actual-delete)) :canceled nil))
                 (splice (append (list :target target :start actual-start)
                                 (unless (zerop actual-delete)
                                   (list :removed-count actual-delete))
                                 (list :inserted (coerce inserted 'vector))
                                 (when outcome (list :outcome outcome))))
                 (removed (subseq target-list actual-start (+ actual-start actual-delete)))
                 (event (session-append (%inbox-session box) :agent/inbox/spliced splice)))
            (when discard-removed
              (loop for message across removed
                    do (agent-dispatch-emit (%inbox-dispatch box) :agent/inbox/discarded
                                            (list :message message))))
            (loop for message across (inbox-spliced-event-inserted event)
                  do (agent-dispatch-emit (%inbox-dispatch box) :agent/inbox/inserted
                                          (list :message message)))
            removed)))))
