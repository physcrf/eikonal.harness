;;;; repair.lisp --- crash-recovery closers for an interrupted session log
;;;;
;;;; Port of packages/core/session/src/repair.ts.
;;;;
;;;; A process can die between two writes, leaving a log whose last turn never
;;;; ended and whose assistant message may have requested tools that never got a
;;;; result.  A provider rejects such a transcript, so a resume has to close it:
;;;; an error result for every unanswered call, then the open step, then the
;;;; turn.  The synthetic events are deterministic — their sequence numbers
;;;; continue the log and their timestamps reuse the last real event's — so a
;;;; reader that repairs twice gets byte-identical answers.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The pending-call table is an ordered alist
;;;;     `Map<ToolCallId, …>' keeps insertion order and overwrites a repeated
;;;;     key in place; an alist with the same two rules is what the transcript
;;;;     order of the synthetic results depends on.
;;;;   The message is built, not minted
;;;;     `createToolResultMessage' mints a fresh uuid, and these closers are
;;;;     deterministic by contract, so the original builds the record directly
;;;;     with an id derived from the call and the sequence number.  The port
;;;;     builds the same plist.
;;;;   `deepFreeze' is the identity
;;;;     See DSH.UTIL.VALUES; the call is kept so the contract stays visible.

(in-package #:dsh.core.session)

;;; A string constant is a DEFPARAMETER, as it is everywhere in this port: SBCL
;;; refuses to redefine a string with DEFCONSTANT, because two spellings of the
;;; same text are not EQL.

(defparameter +tool-not-started+ "TOOL_NOT_STARTED"
  "Recovery code for an assistant tool request that never reached a recorded call start.")

(defparameter +tool-outcome-unknown+ "TOOL_OUTCOME_UNKNOWN"
  "Recovery code for a recorded tool call whose completed outcome was not durably recorded.")

(defparameter +tool-not-started-text+
  "The tool call was interrupted before the Harness recorded it as started. Retry it if it is still needed."
  "What the model is told about a call the crash left before its start.")

(defparameter +tool-outcome-unknown-text+
  (concatenate 'string
               "The tool call was interrupted after it was recorded, but no result"
               " was durably recorded. Its outcome is unknown. Decide whether to"
               " retry from the tool semantics: retry only if the operation is"
               " read-only or idempotent; if it may have side effects, first"
               " verify external state or ask the user. Do not retry blindly.")
  "What the model is told about a call whose outcome nobody recorded.

The instruction is deliberately not \"retry\": the tool may have run, so a blind
retry could apply a side effect twice.")

;;; ---------------------------------------------------------------------------
;;; The pending-call table
;;; ---------------------------------------------------------------------------

(defun %pending-set (pending call-id step)
  "Register CALL-ID as pending in step STEP.

A repeated registration replaces the entry in place, dropping any recorded call
sequence, which is what `Map.set' does: the assistant message that registered it
is the authority on which step the call belongs to, and a later message for the
same id is a different call that happens to share an id."
  (let ((cell (assoc call-id pending :test #'equal)))
    (if cell
        (progn (setf (cdr cell) (cons step nil)) pending)
        (append pending (list (cons call-id (cons step nil)))))))

(defun %pending-cite (pending call-id seq)
  "Record SEQ as the `tool/call' event that started CALL-ID, when it is pending.

A `tool/call' with no matching assistant block is an orphan the repair cannot
answer, so it is ignored rather than registered."
  (let ((cell (assoc call-id pending :test #'equal)))
    (when cell (setf (cdr (cdr cell)) seq)))
  pending)

(defun %pending-delete (pending call-id)
  "Drop CALL-ID from PENDING, which answers a call exactly once."
  (remove call-id pending :key #'car :test #'equal))

;;; ---------------------------------------------------------------------------
;;; The synthetic closer events
;;; ---------------------------------------------------------------------------

(defun %interrupted-tool-result (call-id seq started)
  "The synthetic error result for CALL-ID, at SEQ, with STARTED telling the two apart.

The message is a user-role tool result whose call identity is written twice, once
as the source it is attributed to and once as the block the model correlates.
Its id is derived rather than minted, so two repairs of one log agree."
  (deep-freeze
   (list :id (format nil "interrupted-tool-result-~a-~a" call-id seq)
         :role :user
         :source (list :kind :tool :call-id call-id)
         :content (vector
                   (list :type :tool-result
                         :tool-call-id call-id
                         :is-error t
                         :content (vector
                                   (list :type :text
                                         :text (if started
                                                   +tool-outcome-unknown-text+
                                                   +tool-not-started-text+))))))))

(defun interrupted-turn-closers (events)
  "Return the synthetic events that close an open tail turn, in order.

EVENTS is the loaded durable log — a valid committed prefix, possibly with a
crash tail.  Unmatched tool calls are answered first, then an open `step/end',
then an `interrupted' `turn/end'; a balanced or empty log answers NIL.  The
answers are not appended by this function: the caller decides whether to write
them, which is what keeps a read of a damaged log side-effect free."
  (let ((open-turn nil)
        (open-step nil)
        (pending '()))
    (loop for event across events
          do (case (event-type event)
               (:turn/start
                (setf open-turn (getf (event-data event) :turn)
                      open-step nil
                      pending '()))
               (:turn/end
                (setf open-turn nil open-step nil pending '()))
               (:step/start
                (setf open-step (getf (event-data event) :step)))
               (:step/end
                (setf pending '() open-step nil))
               (:assistant/message
                ;; The assistant message carries the tool-call blocks; each stays
                ;; pending until a tool/result with the same call id is logged.
                (loop for block across (getf (getf (event-data event) :message) :content)
                      do (when (eq (getf block :type) :tool-call)
                           (setf pending (%pending-set pending
                                                       (getf block :id)
                                                       (getf (event-data event) :step))))))
               (:tool/call
                (setf pending (%pending-cite pending
                                             (getf (event-data event) :call-id)
                                             (event-seq event))))
               (:tool/result
                (setf pending (%pending-delete
                               pending
                               (getf (getf (getf (event-data event) :message) :source)
                                     :call-id))))
               (t nil)))
    (let ((last (and (plusp (length events)) (aref events (1- (length events))))))
      (when (or (null open-turn) (null last))
        (return-from interrupted-turn-closers '()))
      ;; The last real event supplies the sequence base and the timestamp, which
      ;; keeps the closers deterministic and never invents a future time.
      (let ((seq (1+ (event-seq last)))
            (time (event-time last))
            (closers '()))
        ;; Close the calls before their step: a provider rejects a dangling
        ;; assistant call, and the alist's order preserves transcript order.
        (dolist (entry pending)
          (let* ((call-id (car entry))
                 (step (cadr entry))
                 (call-seq (cddr entry))
                 (started (not (null call-seq)))
                 (data (list :turn open-turn
                             :step step
                             :message (%interrupted-tool-result call-id seq started)
                             :error (if started
                                        (list :name "ToolOutcomeUnknownError"
                                              :code +tool-outcome-unknown+)
                                        (list :name "ToolNotStartedError"
                                              :code +tool-not-started+))))
                 (event (list :type :tool/result
                              :seq seq
                              :time time
                              :data data
                              :surface-op :append)))
            (when started
              (setf (getf event :source-event-seqs) (vector call-seq)))
            (push event closers)
            (incf seq)))
        ;; Close an open step next: a turn/end while a step is open is an
        ;; invariant violation, so the step's boundary must come first.
        (when open-step
          (push (list :type :step/end :seq seq :time time
                      :data (list :turn open-turn :step open-step))
                closers)
          (incf seq))
        (push (list :type :turn/end :seq seq :time time
                    :data (list :turn open-turn :reason (list :kind :interrupted)))
              closers)
        (nreverse closers)))))
