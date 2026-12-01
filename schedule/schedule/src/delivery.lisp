;;;; delivery.lisp --- retained delivery history and the durable task
;;;;
;;;; Port of `delivery-history.ts' and the schema half of `storage.ts' in
;;;; `packages/schedule/schedule/src/'.
;;;;
;;;; Differences from the original:
;;;;   Records are keyword plists
;;;;     A receipt is `(:scheduled-at … :delivered-at … :message-id … [:prompt …])'
;;;;     and a task `(:session-id … :record … :status :active|:inactive
;;;;     [:last-delivery …] [:delivery-history …])'; the durable JSON keeps its own
;;;;     member names, which `DECODE-SCHEDULE-TASK' reads.
;;;;   The storage domain is not ported
;;;;     `defineDomain'/`domainTable' belong to the storage composition; this module
;;;;     keeps the decode rules the domain enforced, so a caller storing tasks
;;;;     anywhere can still refuse a malformed one.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +day-ms+ 86400000
  :test #'equalp
  :documentation "Milliseconds in one day, the unit a retention window is stated in.")

(defun delivery-history-of (task)
  "TASK's retained history, or the legacy shape its last receipt implies."
  (or (getf task :delivery-history)
      (let ((last (getf task :last-delivery)))
        (list :records (coerce (if last (list last) '()) 'vector)
              :earlier-records-unavailable t))))

(defun append-delivery (task receipt bounds)
  "TASK's last delivery and history after RECEIPT, pruned to BOUNDS.

BOUNDS is `(:days N :records N)'.  The appended record carries the task's prompt,
because the receipt itself does not."
  (let* ((history (delivery-history-of task))
         (prompt (getf (getf task :record) :prompt))
         (appended (append (coerce (getf history :records) 'list)
                           (list (append receipt (when prompt (list :prompt prompt))))))
         (floor (- (parse-offset-instant (getf receipt :delivered-at))
                   (* (getf bounds :days) +day-ms+)))
         (recent (remove-if (lambda (record)
                              (< (parse-offset-instant (getf record :delivered-at)) floor))
                            appended))
         (records (if (> (length recent) (getf bounds :records))
                      (last recent (getf bounds :records))
                      recent))
         (pruned (or (/= (length records) (length appended))
                     (getf history :earlier-records-pruned))))
    (list :last-delivery receipt
          :delivery-history (append (list :records (coerce records 'vector)
                                          :earlier-records-unavailable
                                          (or (getf history :earlier-records-unavailable)
                                              (/= (length records) (length appended))))
                                    (when pruned
                                      (list :earlier-records-pruned t))))))

(defun delivery-history-page (task request retention)
  "One newest-first page of TASK's deliveries.

REQUEST is `(:id … :limit N [:before MESSAGE-ID])'.  A cursor that names no retained
delivery answers `(:id … :code :delivery-cursor-not-found)'."
  (let* ((history (delivery-history-of task))
         (records (coerce (getf history :records) 'list))
         (before (getf request :before))
         (end (if before
                  (or (position before records
                                :key (lambda (record) (getf record :message-id))
                                :test #'equal)
                      -1)
                  (length records))))
    (when (eql end -1)
      (return-from delivery-history-page
        (list :id (getf request :id) :code :delivery-cursor-not-found)))
    (let* ((start (max 0 (- end (getf request :limit))))
           (page (reverse (subseq records start end)))
           (oldest (car (last page))))
      (append (list :id (getf request :id)
                    :records (coerce page 'vector)
                    :earlier-records-unavailable (getf history :earlier-records-unavailable)
                    :earlier-records-pruned (and (getf history :earlier-records-pruned) t)
                    :retention (copy-list retention))
              (when (and oldest (plusp start))
                (list :next-before (getf oldest :message-id)))))))

;;; ---------------------------------------------------------------------------
;;; The durable task
;;; ---------------------------------------------------------------------------

(defun decode-delivery-receipt (object)
  "OBJECT decoded as one strict delivery receipt."
  (unless (%exact-keys-p object '("scheduledAt" "deliveredAt" "messageId"))
    (error 'schedule-log-error
           :message "a delivery receipt must contain exactly scheduledAt, deliveredAt, and messageId"))
  (let ((message-id (js-get object "messageId")))
    (unless (and (stringp message-id)
                 (plusp (length message-id))
                 (equal message-id (string-trim '(#\Space #\Tab) message-id)))
      (error 'schedule-log-error
             :message "delivery messageId must be a non-empty string without surrounding whitespace"))
    (list :scheduled-at (decode-instant (js-get object "scheduledAt"))
          :delivered-at (decode-instant (js-get object "deliveredAt"))
          :message-id message-id)))

(defun decode-delivery-history (object)
  "OBJECT decoded as one strict delivery history."
  (unless (%exact-keys-p object
                         '("records" "earlierRecordsUnavailable")
                         '("earlierRecordsPruned"))
    (error 'schedule-log-error
           :message "a delivery history must contain records and earlierRecordsUnavailable"))
  (let* ((raw (js-get object "records"))
         (records (if (vectorp raw)
                      (loop for record across raw collect (decode-delivery-receipt record))
                      (error 'schedule-log-error
                             :message "delivery history records must be an array")))
         (ids (mapcar (lambda (record) (getf record :message-id)) records)))
    (unless (= (length ids) (length (remove-duplicates ids :test #'equal)))
      (error 'schedule-log-error
             :message "Delivery history message identities must be unique within a task"))
    (append (list :records (coerce records 'vector)
                  :earlier-records-unavailable (and (js-get object "earlierRecordsUnavailable") t))
            (when (js-get object "earlierRecordsPruned")
              (list :earlier-records-pruned t)))))

(defun decode-schedule-task (object)
  "OBJECT decoded as one durable task.

The latest retained receipt must agree with `lastDelivery', and no history may be
stored while `lastDelivery' is absent."
  (unless (%exact-keys-p object
                         '("sessionId" "record")
                         '("status" "lastDelivery" "deliveryHistory"))
    (error 'schedule-log-error
           :message "a schedule task must contain sessionId and record, with optional status, lastDelivery, and deliveryHistory"))
  (let ((session-id (js-get object "sessionId")))
    (unless (and (stringp session-id) (plusp (length session-id)))
      (error 'schedule-log-error :message "schedule task sessionId must be a non-empty string"))
    (let* ((status (or (js-get object "status") "active"))
           (record (decode-schedule-record (js-get object "record")))
           (last (let ((value (js-get object "lastDelivery")))
                   (and value (decode-delivery-receipt value))))
           (history (let ((value (js-get object "deliveryHistory")))
                      (and value (decode-delivery-history value)))))
      (unless (member status '("active" "inactive") :test #'equal)
        (error 'schedule-log-error
               :message "schedule task status must be active or inactive"))
      (when history
        (let ((latest (car (last (coerce (getf history :records) 'list)))))
          (cond
            ((null latest)
             (when last
               (error 'schedule-log-error
                      :message "Last delivery must match the latest saved delivery receipt")))
            ((or (null last)
                 (not (equal (getf latest :scheduled-at) (getf last :scheduled-at)))
                 (not (equal (getf latest :delivered-at) (getf last :delivered-at)))
                 (not (equal (getf latest :message-id) (getf last :message-id))))
             (error 'schedule-log-error
                    :message "Last delivery must match the latest saved delivery receipt")))))
      (append (list :session-id session-id
                    :record record
                    :status (if (equal status "active") :active :inactive))
              (when last (list :last-delivery last))
              (when history (list :delivery-history history))))))
