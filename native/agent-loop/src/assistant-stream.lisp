;;;; assistant-stream.lisp --- process-local assistant attempt framing and durable
;;;; stream accumulation
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/assistant-stream.ts).
;;;;
;;;; One model attempt folded into one compact stream plus ordered transient
;;;; frames.  The frames are process-local: nothing consumes them but a live
;;;; presentation, and the durable account is the compact stream the settlement
;;;; event carries.  Both come from the same chunks, and the two accumulators are
;;;; fed from the one call to PUSH, so the live view and the log cannot disagree.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The clock is `cosmokit:now-milliseconds'
;;;;     `Date.now()' is the port's wall clock, which is what the session log
;;;;     stamps its own events with.
;;;;
;;;;   `LlmAttemptId' is the string itself
;;;;     The original brands the attempt identity with a phantom type.  A brand
;;;;     has no run-time counterpart, so the attempt id is the interpolated
;;;;     string.
;;;;
;;;;   The frames are plists
;;;;     `AssistantStreamFrame' is a discriminated union with no run-time
;;;;     presence.  A frame is a plist whose `:TYPE' is `:START', `:CHUNK', or
;;;;     `:END', and the settlement outcome is a nested plist.  The driver wraps
;;;;     each one as the payload of `agent/assistant-stream'.
;;;;
;;;;   `settle' takes a thunk
;;;;     `append' is the original's synchronous durable append; here it is a
;;;;     zero-argument function answering the committed sequence number, because
;;;;     the settlement event's shape belongs to the driver that appends it.

(in-package #:eikonal.harness.native.agent-loop)

(defclass assistant-stream-attempt ()
  ((session-id :initarg :session-id :reader %attempt-session-id)
   (attempt-number :initarg :attempt-number :reader %attempt-number)
   (next-revision :initarg :next-revision :reader %attempt-next-revision)
   (turn :initarg :turn :reader attempt-turn)
   (step :initarg :step :reader attempt-step)
   (emit :initarg :emit :reader %attempt-emit)
   (accumulator :initform (eikonal.harness.native.llm:make-assistant-stream-accumulator)
                :reader %attempt-accumulator)
   (assembler :initform (eikonal.harness.native.llm:make-block-assembler)
              :reader %attempt-assembler)
   (index :initform 0 :accessor %attempt-index)
   (terminal :initform nil :accessor %attempt-terminal)
   (attempt-id :reader attempt-id))
  (:documentation
   "Folds one model attempt into one compact stream plus ordered transient frames.

SESSION-ID and ATTEMPT-NUMBER form the attempt identity, which is unique within
this agent's lifecycle; NEXT-REVISION allocates each emitted frame's revision;
TURN and STEP are the durable positions owning the request; and EMIT publishes one
frame."))

(defun make-assistant-stream-attempt (session-id attempt-number next-revision turn step emit)
  "One attempt folding SESSION-ID's ATTEMPT-NUMBER under the given framing."
  (let ((attempt (make-instance 'assistant-stream-attempt
                                :session-id session-id
                                :attempt-number attempt-number
                                :next-revision next-revision
                                :turn turn
                                :step step
                                :emit emit)))
    (setf (slot-value attempt 'attempt-id)
          (format nil "~a:~a" session-id attempt-number))
    attempt))

(defun attempt-ended-p (attempt)
  "Whether ATTEMPT has emitted its terminal frame."
  (%attempt-terminal attempt))

(defun %attempt-emit-frame (attempt frame)
  "Publish FRAME through ATTEMPT's emitter."
  (funcall (%attempt-emit attempt) frame))

(defun attempt-start (attempt)
  "Publish the opening marker before the first delivered chunk."
  (%attempt-emit-frame attempt
                       (list :type :start
                             :attempt-id (attempt-id attempt)
                             :revision (funcall (%attempt-next-revision attempt))
                             :turn (attempt-turn attempt)
                             :step (attempt-step attempt))))

(defun attempt-push (attempt chunk)
  "Snapshot one chunk once, then feed durable compaction, assembly, and live publication."
  (let* ((timed (eikonal.harness.native.llm:accumulator-push
                 (%attempt-accumulator attempt)
                 (list :time (cosmokit:now-milliseconds) :chunk chunk)))
         (snapshot (getf timed :chunk))
         (index (%attempt-index attempt)))
    (eikonal.harness.native.llm:assembler-push (%attempt-assembler attempt) snapshot)
    (setf (%attempt-index attempt) (1+ index))
    (%attempt-emit-frame attempt
                         (list :type :chunk
                               :attempt-id (attempt-id attempt)
                               :revision (funcall (%attempt-next-revision attempt))
                               :index index
                               :time (getf timed :time)
                               :chunk snapshot))))

(defun attempt-settle (attempt event-type append)
  "Publish terminal settlement after the matching durable event commits.

EVENT-TYPE is the durable settlement type and APPEND the synchronous durable
append answering its committed sequence number.  A rejected append abandons the
attempt and re-signals: no durable row exists to settle against."
  (let ((seq nil))
    (handler-case (setf seq (funcall append))
      (error (condition)
        (attempt-abandon attempt)
        (error condition)))
    (setf (%attempt-terminal attempt) t)
    (%attempt-emit-frame attempt
                         (list :type :end
                               :attempt-id (attempt-id attempt)
                               :revision (funcall (%attempt-next-revision attempt))
                               :index (%attempt-index attempt)
                               :outcome (list :kind :committed
                                              :event-type event-type
                                              :seq seq)))))

(defun attempt-abandon (attempt)
  "Publish abandonment when no durable attempt event can be committed."
  (setf (%attempt-terminal attempt) t)
  (%attempt-emit-frame attempt
                       (list :type :end
                             :attempt-id (attempt-id attempt)
                             :revision (funcall (%attempt-next-revision attempt))
                             :index (%attempt-index attempt)
                             :outcome (list :kind :abandoned))))

(defun attempt-stream (attempt)
  "The exact compact stream for the final durable event."
  (eikonal.harness.native.llm:accumulator-snapshot (%attempt-accumulator attempt)))

(defun attempt-blocks (attempt)
  "The canonical completed-message blocks from the same chunks."
  (eikonal.harness.native.llm:assembler-blocks (%attempt-assembler attempt)))

(defun attempt-interrupted-blocks (attempt)
  "The safe visible prefix when cancellation interrupts the attempt."
  (eikonal.harness.native.llm:assembler-interrupted-blocks (%attempt-assembler attempt)))

(defun attempt-usage (attempt)
  "The latest adapter-reported usage in the stream, or NIL."
  (eikonal.harness.native.llm:assembler-usage (%attempt-assembler attempt)))

(defun attempt-finish (attempt)
  "The terminal reason, defaulting to stop when the stream omitted one."
  (eikonal.harness.native.llm:assembler-finish (%attempt-assembler attempt)))

(defun attempt-replay-state (attempt)
  "The replay state carried by the terminal finish record, or NIL."
  (eikonal.harness.native.llm:assembler-replay-state (%attempt-assembler attempt)))
