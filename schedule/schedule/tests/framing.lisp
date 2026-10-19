;;;; framing.lisp --- the model-facing reminder text

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun one-shot-record (&key (id "sched-1") (prompt "stretch")
                             (scheduled-at "2026-01-01T09:00:00Z"))
  (list :id id :kind :once :prompt prompt :scheduled-at scheduled-at))

(test a-one-shot-reminder-carries-the-fixed-framing
  (let ((text (render-reminder-framing (one-shot-record))))
    (is (search "[SCHEDULE REMINDER]" text))
    (is (search +scheduled-message-framing+ text))
    (is (search "schedule_id_json: \"sched-1\"" text))
    (is (search "occurrence_at: 2026-01-01T09:00:00Z" text))
    (is (search "reminder_prompt_json: \"stretch\"" text)))
  ;; The prompt is JSON-quoted, so a quote inside it cannot break the framing.
  (let ((text (render-reminder-framing (one-shot-record :prompt "say \"hi\""))))
    (is (search "reminder_prompt_json: \"say \\\"hi\\\"\"" text))))

(test a-recurring-batch-lists-every-reminder-in-order
  (let* ((first (one-shot-record :id "a" :prompt "one"))
         (second (one-shot-record :id "b" :prompt "two"))
         (text (render-recurring-reminder-batch-framing
                (list (list :record first :occurrence-at "2026-01-01T09:00:00Z")
                      (list :record second :occurrence-at "2026-01-01T10:00:00Z")))))
    (is (search "[SCHEDULE REMINDER BATCH]" text))
    (is (search +scheduled-message-framing+ text))
    (is (search "reminders_json:" text))
    ;; The payload is valid JSON and keeps the delivery order.
    (let* ((json (subseq text (+ (search "reminders_json: " text)
                                 (length "reminders_json: "))))
           (parsed (eikonal.harness.util.json:json-parse json)))
      (is (= 2 (length parsed)))
      (is (equal "a" (eikonal.harness.util.json:json-object-field (aref parsed 0) "schedule_id")))
      (is (equal "b" (eikonal.harness.util.json:json-object-field (aref parsed 1) "schedule_id")))
      (is (equal "two" (eikonal.harness.util.json:json-object-field (aref parsed 1) "reminder_prompt"))))))
