;;;; view.lisp --- the model-facing view and the reminder framing

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun viewed-record (&key (at "2024-01-02T03:05:05.000Z"))
  (list :id "schedule-1" :kind :every :title "Remind" :prompt "water"
        :every-seconds 60 :scheduled-at at))

(test a-view-states-whether-the-target-is-past
  ;; Now is before the target: scheduled.
  (let ((view (schedule-view (viewed-record) 1704164600000)))
    (is (eq :scheduled (getf view :state)))
    (is (eq :host (getf view :delivery-mode)))
    ;; The record's own members are all present.
    (is (equal "schedule-1" (getf view :id)))
    (is (= 60 (getf view :every-seconds))))
  ;; A decision at or after the target is overdue.
  ;; The target itself, and any later decision, is overdue.
  (is (eq :overdue (getf (schedule-view (viewed-record) 1704164705000) :state)))
  (is (eq :overdue (getf (schedule-view (viewed-record) 1704165000000) :state))))

(test a-reminder-framing-names-its-id-and-prompt
  (let ((text (render-reminder-framing (viewed-record))))
    (is (search "[SCHEDULE REMINDER]" text))
    (is (search "This is a scheduled message from the user" text))
    (is (search "schedule_id_json: \"schedule-1\"" text))
    (is (search "occurrence_at: 2024-01-02T03:05:05.000Z" text))
    (is (search "reminder_prompt_json: \"water\"" text)))
  ;; A prompt with a quote is escaped, not left to break the line.
  (let* ((record (viewed-record))
         (copy (copy-list record)))
    (setf (getf copy :prompt) "say \"hi\"")
    (is (search "reminder_prompt_json: \"say \\\"hi\\\"\""
                (render-reminder-framing copy)))))

(test a-recurring-batch-framing-lists-each-reminder
  (let* ((first (viewed-record))
         (second (let ((copy (viewed-record)))
                   (setf (getf copy :id) "schedule-2")
                   (setf (getf copy :prompt) "tea")
                   copy))
         (text (render-recurring-reminder-batch-framing
                (list (list :record first :occurrence-at "2024-01-02T03:05:05.000Z")
                      (list :record second :occurrence-at "2024-01-02T04:00:00.000Z")))))
    (is (search "[SCHEDULE REMINDER BATCH]" text))
    (is (search "\"schedule_id\":\"schedule-1\"" text))
    (is (search "\"occurrence_at\":\"2024-01-02T04:00:00.000Z\"" text))
    (is (search "\"reminder_prompt\":\"tea\"" text))
    ;; The batch is one JSON array with both reminders, in order.
    (is (not (null (search "reminders_json: " text))))
    (is (< (search "\"schedule-1\"" text) (search "\"schedule-2\"" text)))))
