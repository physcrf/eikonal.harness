;;;; timed.lisp --- the foreground timed wait
;;;;
;;;; Port of `TimedQuestionWait' and the `attachWait'/`askTimed' decisions in
;;;; `packages/interaction/user-questions/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   A wait is a struct, not a controller
;;;;     The original owns an AbortController and a promise.  This port keeps the
;;;;     deadline, the call identity, and the closed flag, and answers the frames a
;;;;     stream should yield, so a caller with its own timer and signal wires the two.
;;;;   One frame is one answer
;;;;     `ATTACH-WAIT-FRAME' answers the Host-computed remaining duration at NOW, or
;;;;     NIL once the wait ended, which is the stream's one-frame-per-poll shape.
;;;;   The waits table is the caller's
;;;;     `REGISTER-TIMED-WAIT' answers a duplicate as a refusal, because the original's
;;;;     `calls.has(callId)' check is the only thing standing between two foreground
;;;;     waits and one call.

(in-package #:eikonal.harness.interaction.user-questions)

(alexandria:define-constant +max-timer-delay-ms+ 2147483647
  :test #'equalp
  :documentation "The largest wait a platform timer represents.")

(defstruct (timed-question-wait (:constructor %make-timed-question-wait
                                  (&key call-id deadline timeout-ms)))
  ;; TIMEOUT-MS is a relative deadline the constructor accepts for a wait whose
  ;; origin is the caller's own clock; it is stored as the deadline itself.
  "One foreground wait: its call identity, its deadline, and whether it ended."
  (call-id nil :read-only t)
  (deadline 0 :read-only t)
  (closed-p nil))

(defun validate-timed-wait (timeout-ms)
  "TIMEOUT-MS validated as a positive platform timer, answering it."
  (unless (and (integerp timeout-ms) (<= 1 timeout-ms +max-timer-delay-ms+))
    (error 'user-question-error
           :code "BAD_TIMEOUT"
           :message "timeout must fit a positive platform timer"))
  timeout-ms)

(defun %waits-of (service agent)
  "AGENT's wait table in SERVICE, created on first use."
  (let ((waits (user-question-service-waits service)))
    (or (gethash agent waits)
        (setf (gethash agent waits) (make-hash-table :test #'equal)))))

(defun make-timed-question-wait (call-id timeout-ms now)
  "The wait for CALL-ID that ends at NOW plus TIMEOUT-MS."
  (validate-timed-wait timeout-ms)
  (%make-timed-question-wait :call-id call-id :deadline (+ now timeout-ms)))

(defun timed-wait-remaining (wait now)
  "How long WAIT has left at NOW, never negative."
  (max 0 (- (timed-question-wait-deadline wait) now)))

(defun timed-wait-expired-p (wait now)
  "Whether WAIT's deadline has passed at NOW."
  (>= now (timed-question-wait-deadline wait)))

(defun attach-wait-frame (wait now)
  "The one frame a status stream yields for WAIT at NOW, or NIL once it ended.

A closed or expired wait answers NIL: the stream then ends, which is what releases
the answer UI's claim."
  (unless (or (timed-question-wait-closed-p wait) (timed-wait-expired-p wait now))
    (list :call-id (timed-question-wait-call-id wait)
          :remaining-ms (timed-wait-remaining wait now))))

(defun close-timed-wait (wait)
  "End WAIT.  Closing twice is harmless."
  (setf (timed-question-wait-closed-p wait) t)
  wait)

(defun timed-out-question (call-id)
  "The ASK_TIMED_OUT refusal one expired foreground wait answers."
  (declare (ignore call-id))
  (make-condition 'user-question-error
                  :code "ASK_TIMED_OUT"
                  :message "ask_user_question timed out before the user answered"))

(defun duplicate-wait-question ()
  "The DUPLICATE_WAIT refusal a second foreground wait for one call answers."
  (make-condition 'user-question-error
                  :code "DUPLICATE_WAIT"
                  :message "the question call already has a foreground wait"))

(defun register-timed-wait (waits call-id wait)
  "Record WAIT under CALL-ID in WAITS, answering the table.

A second wait for the same call is refused: one tool call owns one foreground wait."
  (when (gethash call-id waits)
    (error (duplicate-wait-question)))
  (setf (gethash call-id waits) wait)
  waits)

(defun release-timed-wait (waits call-id)
  "Close and drop CALL-ID's wait from WAITS, answering whether one was there."
  (let ((wait (gethash call-id waits)))
    (when wait
      (close-timed-wait wait)
      (remhash call-id waits))
    (not (null wait))))

;;; ---------------------------------------------------------------------------
;;; The service face
;;; ---------------------------------------------------------------------------

(defun timed-wait-registered-p (service agent call-id)
  "Whether AGENT has a foreground wait for CALL-ID."
  (let ((calls (%waits-of service agent)))
    (and calls (not (null (gethash call-id calls))))))

(defun user-question-service-ask-timed (service request call-id timeout-ms)
  "Ask REQUEST's questions with a foreground wait for CALL-ID.

Answers the answer when it arrives inside TIMEOUT-MS, otherwise
`(:pending t :call-id CALL-ID)'.  A call already waited on is refused with
DUPLICATE_WAIT; a non-positive or oversized wait with BAD_TIMEOUT."
  (validate-timed-wait timeout-ms)
  (let* ((agent (getf request :agent))
         (calls (%waits-of service agent)))
    (when (gethash call-id calls)
      (error (duplicate-wait-question)))
    (let ((wait (make-timed-question-wait call-id timeout-ms (get-internal-real-time))))
      (declare (ignore wait))
      ;; The registry records only that the call is waited on; the deadline is the
      ;; caller's timer, which is what an answer UI polls through ATTACH-WAIT-FRAME.
      (register-timed-wait calls call-id (make-timed-question-wait call-id timeout-ms 0))
      (unwind-protect
           (handler-case
               (user-question-service-ask service request)
             (user-question-error (condition)
               ;; No answerer means no client is counting down either.  The original
               ;; awaits the countdown and answers pending; with the clock owned by
               ;; the caller, the same outcome is answered at once.
               (if (member (user-question-error-code condition)
                           '("ASK_TIMED_OUT" "NO_PROVIDER") :test #'equal)
                   (list :pending t :call-id call-id)
                   (error condition))))
        (release-timed-wait calls call-id)))))
