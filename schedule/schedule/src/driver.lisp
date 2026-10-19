;;;; driver.lisp --- the timer pass and its loop
;;;;
;;;; The loop `packages/schedule/schedule/src/index.ts' runs: sleep until the next active
;;;; target, deliver every due task, and re-arm from what is still active.  The decisions
;;;; that pass makes — which tasks are due, what the next delay is — live in RUNTIME.LISP;
;;;; this file is the driver that applies them, with the clock, the sleep, and the delivery
;;;; injected so a test can run a whole schedule without waiting.
;;;;
;;;; Differences from the original:
;;;;   The loop is a function of the seams
;;;;     The original owns a `setTimeout' chain and a Session subscriber.  Here
;;;;     `SCHEDULE-DRIVER-PASS' answers what one pass did, and `SCHEDULE-DRIVER-LOOP'
;;;;     repeats it until nothing is scheduled or the driver is disposed; the caller supplies
;;;;     `now', `sleep', the task snapshot, and the delivery.
;;;;   A pass reports its outcome
;;;;     `(:delay MS :failed IDS)' is what the next pass needs, and what a test asserts.

(in-package #:eikonal.harness.schedule.schedule)

(defstruct (schedule-driver
            (:constructor make-schedule-driver
                (&key tasks now deliver sleep)))
  "One schedule's timer loop, over injected seams.

TASKS answers the current task snapshots; NOW answers the current instant in ms; DELIVER
takes the due tasks and answers the ids whose delivery failed; SLEEP waits a number of
milliseconds."
  (tasks (lambda () '()))
  (now (lambda () 0))
  (deliver (lambda (due) (declare (ignore due)) '()))
  (sleep (lambda (ms) (declare (ignore ms)) nil))
  (disposed-p nil)
  (passes 0))

(defun schedule-driver-dispose (driver)
  "Stop DRIVER: no further pass runs."
  (setf (schedule-driver-disposed-p driver) t)
  nil)

(defun schedule-driver-pass (driver)
  "Run one timer pass, answering `(:delay MS|NIL :due N :failed IDS)'.

A failed delivery is not re-armed in this pass — its target stays due, so the next pass
retries it, but the timer does not spin on it."
  (let* ((now (funcall (schedule-driver-now driver)))
         (tasks (funcall (schedule-driver-tasks driver)))
         (due (due-tasks tasks now))
         (failed (if due
                     (or (funcall (schedule-driver-deliver driver) due) '())
                     '()))
         (delay (next-timer-delay tasks failed now)))
    (incf (schedule-driver-passes driver))
    (list :delay delay :due (length due) :failed failed)))

(defun schedule-driver-loop (driver &key (max-passes 1000))
  "Run passes until nothing is scheduled, DRIVER is disposed, or MAX-PASSES is reached.

Answers the last pass's outcome.  A pass whose delay is NIL means no active task is left,
which is where the original's timer chain stops."
  (let ((outcome nil))
    (dotimes (index max-passes outcome)
      (when (schedule-driver-disposed-p driver)
        (return outcome))
      (setf outcome (schedule-driver-pass driver))
      (when (null (getf outcome :delay))
        (return outcome))
      (funcall (schedule-driver-sleep driver) (getf outcome :delay)))))

;;; ---------------------------------------------------------------------------
;;; Delivering one pass
;;; ---------------------------------------------------------------------------

(defun %recurring-reminders (admitted now)
  "ADMITTED's recurring members with the occurrence each is delivered for."
  (loop for task in admitted
        when (recurring-record-p (getf task :record))
          collect (list :record (getf task :record)
                        :occurrence-at (getf (resolve-recurring-occurrence
                                              (getf task :record) now)
                                             :occurrence-at))))

(defun deliver-due-tasks (tasks now deps)
  "Deliver every due task in TASKS at NOW, answering what the pass did.

DEPS supplies the session seams: `:resolve-session' answers the session a task belongs
to (or signals), `:append-message' takes the session and the rendered text and answers
the message id, `:flush' takes the session and answers whether persistence acknowledged
the reminder, and `:commit' stores one next task.

A group whose session cannot be resolved, whose append fails, or whose flush is not
acknowledged is reported through `:failed' and keeps its timer obligation: a reminder
that was never persisted must not be committed as delivered."
  (let ((handled '())
        (failed '())
        (delivered 0)
        (groups 0)
        (receipts '()))
    (dolist (task (due-tasks tasks now))
      (unless (member (getf (getf task :record) :id) handled :test #'equal)
        (let* ((group (delivery-group (due-tasks tasks now) task))
               (admitted (admitted-tasks group now)))
          (dolist (member group)
            (push (getf (getf member :record) :id) handled))
          (when admitted
            (incf groups)
            (handler-case
                (let* ((session (funcall (getf deps :resolve-session)
                                         (getf task :session-id)))
                       (recurring (%recurring-reminders admitted now))
                       (text (if (recurring-record-p (getf task :record))
                                 (render-recurring-reminder-batch-framing recurring)
                                 (render-reminder-framing (getf task :record))))
                       (message-id (funcall (getf deps :append-message) session text)))
                  (unless (funcall (getf deps :flush) session)
                    (error "Session persistence did not acknowledge the reminder"))
                  ;; A receipt's timestamps are ISO instants, not milliseconds: DELIVERED-AT
                  ;; is the delivered occurrence's own committed target.
                  (dolist (commitment (plan-deliveries
                                       admitted now message-id
                                       (getf (getf task :record) :scheduled-at)))
                    (funcall (getf deps :commit) commitment)
                    (push (getf (getf commitment :record) :id) receipts))
                  (incf delivered (length admitted)))
              (error (condition)
                ;; A failed delivery keeps its obligation, and the reason goes to the
                ;; caller's `:on-error' seam: a silent failure is indistinguishable from
                ;; "nothing was due" in the next pass's log.
                (when (getf deps :on-error)
                  (funcall (getf deps :on-error)
                           (getf (getf task :record) :id) condition))
                (dolist (member admitted)
                  (push (getf (getf member :record) :id) failed))))))))
    (list :delivered delivered :groups groups
          :failed (nreverse failed) :committed (nreverse receipts))))
