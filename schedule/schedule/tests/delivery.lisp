;;;; delivery.lisp --- retained delivery history and the durable task

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun receipt (message-id delivered-at &key (scheduled-at "2024-01-02T03:00:00.000Z"))
  (list :scheduled-at scheduled-at :delivered-at delivered-at :message-id message-id))

(defun task-with (&key receipt history)
  (append (list :session-id "session-1"
                :record (list :id "schedule-1" :kind :every :prompt "water"
                              :every-seconds 60
                              :scheduled-at "2024-01-02T03:00:00.000Z")
                :status :active)
          (when receipt (list :last-delivery receipt))
          (when history (list :delivery-history history))))

(test appending-a-delivery-keeps-its-prompt
  (let* ((task (task-with))
         (result (append-delivery task (receipt "m1" "2024-01-02T03:00:01.000Z")
                                  (list :days 7 :records 100)))
         (records (coerce (getf (getf result :delivery-history) :records) 'list)))
    (is (equal "m1" (getf (first records) :message-id)))
    (is (equal "water" (getf (first records) :prompt)))
    ;; The last delivery stays the bare receipt: the prompt travels in the history.
    (is (equal "m1" (getf (getf result :last-delivery) :message-id)))
    (is (null (getf (getf result :last-delivery) :prompt)))))

(test a-window-and-a-cap-prune-the-history
  (let* ((task (task-with))
         (bounds (list :days 1 :records 2))
         (result
           (append-delivery
            (append-delivery
             (append-delivery
              (append-delivery task (receipt "m1" "2024-01-01T00:00:00.000Z") bounds)
              (receipt "m2" "2024-01-01T12:00:00.000Z") bounds)
             (receipt "m3" "2024-01-02T00:00:00.000Z") bounds)
            (receipt "m4" "2024-01-02T06:00:00.000Z") bounds))
         (history (getf result :delivery-history))
         (records (coerce (getf history :records) 'list)))
    ;; The cap keeps the newest two.
    (is (equal '("m3" "m4") (mapcar (lambda (record) (getf record :message-id)) records)))
    ;; Pruning is recorded, and the legacy flag stays true once set.
    (is (getf history :earlier-records-pruned))
    (is (getf history :earlier-records-unavailable)))
  ;; The day window alone prunes: an old record falls out of a one-day window.
  (let* ((task (task-with))
         (bounds (list :days 1 :records 100))
         (result (append-delivery
                  (append-delivery task (receipt "old" "2023-12-01T00:00:00.000Z") bounds)
                  (receipt "new" "2024-01-02T00:00:00.000Z") bounds))
         (records (coerce (getf (getf result :delivery-history) :records) 'list)))
    (is (equal '("new") (mapcar (lambda (record) (getf record :message-id)) records)))))

(test a-legalcy-task-exposes-only-its-last-receipt
  (let* ((task (task-with :receipt (receipt "m1" "2024-01-02T03:00:01.000Z")))
         (history (delivery-history-of task)))
    (is (= 1 (length (getf history :records))))
    (is (getf history :earlier-records-unavailable)))
  ;; A task with neither reads as an empty, unavailable history.
  (let ((history (delivery-history-of (task-with))))
    (is (zerop (length (getf history :records))))
    (is (getf history :earlier-records-unavailable))))

(test a-page-is-newest-first-and-cursors-exclusively
  (let* ((bounds (list :days 30 :records 100))
         (task (append-delivery
                (append-delivery
                 (append-delivery (task-with)
                                  (receipt "m1" "2024-01-02T03:00:01.000Z") bounds)
                 (receipt "m2" "2024-01-02T03:01:01.000Z") bounds)
                (receipt "m3" "2024-01-02T03:02:01.000Z") bounds))
         (request (list :id "schedule-1" :limit 2))
         (page (delivery-history-page task request bounds)))
    ;; The newest two, in reverse append order.
    (is (equal '("m3" "m2")
               (mapcar (lambda (record) (getf record :message-id))
                       (coerce (getf page :records) 'list))))
    ;; A next cursor names the oldest record of this page.
    (is (equal "m2" (getf page :next-before)))
    ;; The next page, before m2, holds m1 and has no further cursor.
    (let ((second (delivery-history-page task (list :id "schedule-1" :limit 2 :before "m2") bounds)))
      (is (equal '("m1") (mapcar (lambda (record) (getf record :message-id))
                                 (coerce (getf second :records) 'list))))
      (is (null (getf second :next-before))))
    ;; An unknown cursor is reported, not empty.
    (let ((missing (delivery-history-page task (list :id "schedule-1" :limit 2 :before "nope") bounds)))
      (is (eq :delivery-cursor-not-found (getf missing :code))))))

(test a-task-decodes-with-its-status-and-receipts
  (let ((task (decode-schedule-task
               (list "sessionId" "session-1"
                     "status" "inactive"
                     "record" (list "id" "schedule-1" "kind" "every" "title" "t"
                                    "prompt" "p" "everySeconds" 60
                                    "scheduledAt" "2024-01-02T03:00:00.000Z")
                     "lastDelivery" (list "scheduledAt" "2024-01-02T03:00:00.000Z"
                                          "deliveredAt" "2024-01-02T03:00:01.000Z"
                                          "messageId" "m1")))))
    (is (equal "session-1" (getf task :session-id)))
    (is (eq :inactive (getf task :status)))
    (is (equal "m1" (getf (getf task :last-delivery) :message-id))))
  ;; The default status is active.
  (let ((task (decode-schedule-task
               (list "sessionId" "s"
                     "record" (list "id" "schedule-1" "kind" "at" "title" "t"
                                    "prompt" "p"
                                    "scheduledAt" "2024-01-02T03:00:00.000Z")))))
    (is (eq :active (getf task :status)))))

(test a-task-whose-history-disagrees-with-its-last-receipt-is-refused
  (let ((message
          (handler-case
              (progn
                (decode-schedule-task
                 (list "sessionId" "s"
                       "record" (list "id" "schedule-1" "kind" "at" "title" "t"
                                      "prompt" "p"
                                      "scheduledAt" "2024-01-02T03:00:00.000Z")
                       "lastDelivery" (list "scheduledAt" "2024-01-02T03:00:00.000Z"
                                            "deliveredAt" "2024-01-02T03:00:01.000Z"
                                            "messageId" "m1")
                       "deliveryHistory" (list "records" (vector)
                                               "earlierRecordsUnavailable" nil)))
                "")
            (schedule-log-error (condition) (schedule-log-error-message condition)))))
    (is (search "Last delivery must match" message)))
  ;; A duplicated message identity is refused.
  (let ((message
          (handler-case
              (progn
                (decode-schedule-task
                 (list "sessionId" "s"
                       "record" (list "id" "schedule-1" "kind" "at" "title" "t"
                                      "prompt" "p"
                                      "scheduledAt" "2024-01-02T03:00:00.000Z")
                       "deliveryHistory"
                       (list "records" (vector (list "scheduledAt" "2024-01-02T03:00:00.000Z"
                                                     "deliveredAt" "2024-01-02T03:00:01.000Z"
                                                     "messageId" "m1")
                                               (list "scheduledAt" "2024-01-02T03:00:00.000Z"
                                                     "deliveredAt" "2024-01-02T03:00:02.000Z"
                                                     "messageId" "m1"))
                             "earlierRecordsUnavailable" nil)))
                "")
            (schedule-log-error (condition) (schedule-log-error-message condition)))))
    (is (search "unique within a task" message))))
