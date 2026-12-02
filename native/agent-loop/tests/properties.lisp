;;;; properties.lisp --- the inbox/turn scheduling invariants
;;;;
;;;; Port of `properties.spec.ts', the property-testing Agent Note.  The claims are
;;;; that every sent message reaches the log exactly once and in order, that turn
;;;; numbers strictly increase, and that the status machine only alternates idle
;;;; and running.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   Enumeration replaces random sampling
;;;;     The original drives `fast-check' with a bounded array generator.  There is
;;;;     no property-testing framework here, and the domain is small enough to be
;;;;     walked: every sequence of one through four items over a three-word corpus,
;;;;     which is a proof over the stated domain rather than a sample of it.  The
;;;;     corpus is fixed so a failure names a schedule a reader can run by hand.
;;;;
;;;;   The burst and the sequential case are one case
;;;;     The original's first two cases differ only in when the driver wakes: it
;;;;     queues a synchronous burst before `await idle', or sends one message and
;;;;     waits.  `agent-followup' answers only once its own turn has ended, so a
;;;;     send is always its own drain and the two schedules are the same one here.
;;;;     They are folded into `EVERY-SEND-FORMS-ITS-OWN-TURN-IN-ORDER'.
;;;;
;;;;   One status pair per send, not one per burst
;;;;     Upstream observes `running' then `idle' once for the whole burst, because
;;;;     its asynchronous driver drains the queue in a single run.  A synchronous
;;;;     send has finished its turn before the next begins, so the trace here is one
;;;;     running/idle pair per message; legality of the alternation is what both
;;;;     assert.
;;;;
;;;; The settle dimension of the original's third case is kept: settling is
;;;; `AGENT-WHEN-IDLE', which answers whether any work remains.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defclass echo-adapter (llm-adapter)
  ()
  (:documentation
   "A never-exhausting adapter: every model call answers the same short reply.

The original's `EchoAdapter', which is deliberately not the scripted adapter: a
schedule runs an unbounded number of turns, so no written-down script could serve
it."))

(defmethod adapter-stream ((adapter echo-adapter) options &key on-chunk)
  (declare (ignore adapter options))
  (text-response "ok"))

(defun harness ()
  "A fresh context with the six deployments, the plugin, and the echo adapter."
  (let ((ctx (plugin-ctx)))
    (llm-register-adapter ctx (list "mock") (make-instance 'echo-adapter))
    ctx))

(defun property-agent (ctx)
  "One agent created through the plugin's factory over the mock route."
  (agent-loop-create (loop-service ctx) "a" (list :provider "mock" :model "mock")))

;;; ---------------------------------------------------------------------------
;;; Walking the schedules
;;; ---------------------------------------------------------------------------

(defun %product (corpus length)
  "Every LENGTH-long sequence over CORPUS, in order."
  (if (zerop length)
      (list '())
      (loop for tail in (%product corpus (1- length))
            nconc (loop for item in corpus collect (cons item tail)))))

(defun %sequences (corpus max-length)
  "Every sequence of one through MAX-LENGTH items of CORPUS, shortest first."
  (loop for length from 1 to max-length
        nconc (%product corpus length)))

(defun %one-through (count)
  "The integers one through COUNT, as a list."
  (loop for index from 1 to count collect index))

;;; ---------------------------------------------------------------------------
;;; Reading one session back
;;; ---------------------------------------------------------------------------

(defun %joined-text (content)
  "CONTENT's blocks joined, nothing for a block that carries no text."
  (let ((parts '()))
    (loop for block across content
          do (push (or (getf block :text) "") parts))
    (apply #'concatenate 'string (nreverse parts))))

(defun user-message-texts (agent)
  "Every user message AGENT's log holds, as its joined text, oldest first."
  (let ((texts '()))
    (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
          when (eq (event-type event) :user/message)
            do (push (%joined-text (getf (event-data event) :content)) texts))
    (nreverse texts)))

(defun %event-turns (agent type)
  "The turn number every event of TYPE in AGENT's log carries, oldest first."
  (let ((turns '()))
    (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
          when (eq (event-type event) type)
            do (push (getf (event-data event) :turn) turns))
    (nreverse turns)))

(defun turn-numbers (agent)
  "Every turn AGENT opened, in order."
  (%event-turns agent :turn/start))

(defun turn-end-numbers (agent)
  "Every turn AGENT closed, in order."
  (%event-turns agent :turn/end))

(defun user-message-counts-by-turn (agent)
  "How many user messages each turn AGENT opened holds, one count per turn."
  (let ((counts '()))
    (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
          do (case (event-type event)
               (:turn/start (push 0 counts))
               (:user/message (incf (car counts)))))
    (nreverse counts)))

(defun recording-status (ctx agent)
  "Answer a thunk answering every status transition AGENT made, oldest first.

The thunk answers a fresh list each call, so a case may read the trace twice."
  (let ((seen '()))
    (context-on ctx 'agent/status
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push (getf payload :status) seen))))
    (lambda () (reverse seen))))

(defun legal-status-trace-p (trace)
  "Whether TRACE is a legal run: idle and running alternate, and it ends idle."
  (and (loop for (left right) on trace
             while right
             never (eq left right))
       (loop for status in trace always (member status '(:idle :running)))
       (or (null trace) (eq (car (last trace)) :idle))))

;;; ---------------------------------------------------------------------------
;;; The invariants
;;; ---------------------------------------------------------------------------

(test every-send-forms-its-own-turn-in-order
  (dolist (texts (%sequences (list "a" "bb" "ccc") 4))
    (let* ((ctx (harness))
           (agent (property-agent ctx))
           (trace (recording-status ctx agent)))
      (dolist (text texts) (agent-followup agent (user-text text)))
      (is (agent-when-idle agent))
      ;; No message lost or reordered.
      (is (same texts (user-message-texts agent)))
      ;; Each send opened its own turn, numbered from one, and closed the same one.
      (is (same (%one-through (length texts)) (turn-numbers agent)))
      (is (same (turn-numbers agent) (turn-end-numbers agent)))
      (is (same (loop repeat (length texts) collect 1)
                (user-message-counts-by-turn agent)))
      (let ((seen (funcall trace)))
        (is (legal-status-trace-p seen))
        (is (same (loop repeat (length texts) append '(:running :idle)) seen)))
      (fiber-dispose (context-fiber ctx)))))

(test settling-between-sends-preserves-the-mapping
  (let* ((words '("a" "bb"))
         (steps (loop for word in words
                      nconc (list (list word t) (list word nil)))))
    ;; Whether a send settles before the next one must not change the mapping.
    (dolist (schedule (%sequences steps 3))
      (let* ((ctx (harness))
             (agent (property-agent ctx)))
        (dolist (step schedule)
          (agent-followup agent (user-text (first step)))
          (when (second step)
            (is (agent-when-idle agent))))
        (let ((sent (mapcar #'first schedule)))
          (is (same sent (user-message-texts agent)))
          (is (same (%one-through (length sent)) (turn-numbers agent)))
          (is (same (turn-numbers agent) (turn-end-numbers agent)))
          (is (same (loop repeat (length sent) collect 1)
                    (user-message-counts-by-turn agent))))
        (fiber-dispose (context-fiber ctx))))))
