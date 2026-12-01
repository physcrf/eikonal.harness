;;;; view.lisp --- the model-facing view of a reminder and its framing
;;;;
;;;; Port of `scheduleView', `renderReminderFraming', and
;;;; `renderRecurringReminderBatchFraming' in
;;;; `packages/schedule/schedule/src/domain.ts'.
;;;;
;;;; Differences from the original:
;;;;   The view is a plist
;;;;     A record with `:STATE' (`:overdue' or `:scheduled') and `:DELIVERY-MODE'
;;;;     (`:host') appended, which is the original's spread object.
;;;;   JSON text comes from the port's writer
;;;;     `JSON.stringify' of a string is `json-stringify' here, and the batch payload
;;;;     is built as string-keyed objects so the writer emits the same member names.

(in-package #:eikonal.harness.schedule.schedule)

(defun schedule-view (record now)
  "RECORD with its timing state, as the model sees one active reminder."
  (append (copy-list record)
          (list :state (if (>= now (parse-offset-instant (getf record :scheduled-at)))
                           :overdue
                           :scheduled)
                :delivery-mode :host)))

(alexandria:define-constant +scheduled-message-framing+ "This is a scheduled message from the user"
  :test #'equalp
  :documentation "The fixed origin line every reminder carries.")

(defun render-reminder-framing (record)
  "The model-visible framing of one due reminder."
  (format nil "[SCHEDULE REMINDER]~%~a~%schedule_id_json: ~a~%occurrence_at: ~a~%reminder_prompt_json: ~a"
          +scheduled-message-framing+
          (eikonal.harness.util.json:json-stringify (getf record :id))
          (getf record :scheduled-at)
          (eikonal.harness.util.json:json-stringify (getf record :prompt))))

(defun render-recurring-reminder-batch-framing (reminders)
  "The model-visible framing of one recurring batch, in the supplied order.

Each reminder is `(:record RECORD :occurrence-at INSTANT)'."
  (let ((payload (map 'vector
                      (lambda (reminder)
                        (let ((record (getf reminder :record)))
                          (list "schedule_id" (getf record :id)
                                "occurrence_at" (getf reminder :occurrence-at)
                                "reminder_prompt" (getf record :prompt))))
                      (coerce reminders 'vector))))
    (format nil "[SCHEDULE REMINDER BATCH]~%~a~%reminders_json: ~a"
            +scheduled-message-framing+
            (eikonal.harness.util.json:json-stringify payload))))
