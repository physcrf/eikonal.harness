;;;; decode.lisp --- the durable record and change decoders
;;;;
;;;; Port of `decodeScheduleRecord' / `decodeScheduleChange' and the version-1
;;;; record shapes in `packages/schedule/schedule/src/domain.ts'.
;;;;
;;;; Differences from the original:
;;;;   A record is a string-keyed plist
;;;;     The durable JSON object keeps its member names, so `JS-GET' compares keys by
;;;;     string; the decoded record re-keys them as keywords for the fold.
;;;;   Wall-clock rules are not decoded yet
;;;;     `daily', `weekly', and `cron' records need the calendar machinery this port
;;;;     has not ported; a stored one is refused with a message that says so rather
;;;;     than decoded wrongly.

(in-package #:eikonal.harness.schedule.schedule)

(defparameter +schedule-change-version+ 1
  "The durable Schedule protocol version these decoders accept.")

(defparameter +utc-instant-scanner+
  (ppcre:create-scanner
   "^(?!0000)\\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\\d|3[01])T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d\\.\\d{3}Z$")
  "A canonical four-digit-year UTC instant.")

(defun js-get (object key)
  "OBJECT's member named by the string KEY, or NIL."
  (loop for (name value) on object by #'cddr
        when (and (stringp name) (equal name key))
          return value))

(defun js-keys (object)
  "OBJECT's member names, in order."
  (loop for (name nil) on object by #'cddr collect name))

(defun %exact-keys-p (object required &optional (optional '()))
  "Whether OBJECT carries exactly REQUIRED plus any OPTIONAL members."
  (and (every (lambda (key) (member key (js-keys object) :test #'equal)) required)
       (every (lambda (key)
                (or (member key required :test #'equal)
                    (member key optional :test #'equal)))
              (js-keys object))))

(defun decode-schedule-id (value)
  "VALUE validated as a session-local id."
  (unless (and (stringp value)
               (plusp (length value))
               (equal value (string-trim '(#\Space #\Tab) value)))
    (error 'schedule-log-error
           :message "schedule id must be a non-empty string without surrounding whitespace"))
  value)

(defun decode-instant (value)
  "VALUE validated as a canonical four-digit-year UTC instant."
  (unless (and (stringp value) (ppcre:scan +utc-instant-scanner+ value))
    (error 'schedule-log-error
           :message "scheduledAt must be a canonical four-digit-year RFC 3339 UTC instant"))
  ;; The shape is not enough: the calendar fields must name a real day.
  (let* ((date (subseq value 0 10))
         (parts (uiop:split-string date :separator "-"))
         (universal (encode-universal-time 0 0 0
                                           (parse-integer (third parts))
                                           (parse-integer (second parts))
                                           (parse-integer (first parts))
                                           0)))
    (declare (ignore universal))
    value))

(defun %decode-stored-title (value)
  "VALUE validated as a stored title."
  (unless (and (stringp value)
               (plusp (length (string-trim '(#\Space #\Tab) value)))
               (equal value (string-trim '(#\Space #\Tab) value)))
    (error 'schedule-log-error
           :message "title is required and must be non-empty after trimming."))
  (when (> (length value) +max-title-length+)
    (error 'schedule-log-error
           :message (format nil "title must be at most ~a characters." +max-title-length+)))
  value)

(defun %decode-prompt (kind value)
  "VALUE validated as the stored prompt of a KIND rule."
  (unless (and (stringp value)
               (plusp (length value))
               (equal value (string-trim '(#\Space #\Tab) value)))
    (error 'schedule-log-error
           :message (format nil "~(~a~) prompt must be non-empty and already trimmed" kind)))
  value)

(defun %record-with (kind id title prompt &rest members)
  "A record plist with the shared members and MEMBERS."
  (append (list :id id :kind kind)
          (when title (list :title title))
          (list :prompt prompt)
          members))

(defun %decode-title (object &optional (historical nil))
  "OBJECT's title, or NIL for a historical record that predates one."
  (let ((value (js-get object "title")))
    (cond
      (value (%decode-stored-title value))
      (historical (when (member "title" (js-keys object) :test #'equal)
                    (%decode-stored-title value)))
      (t (error 'schedule-log-error
                :message "title is required and must be non-empty after trimming.")))))

(defun decode-after-record (object)
  "OBJECT decoded as a version-1 `after' record."
  (unless (%exact-keys-p object
                         '("id" "kind" "prompt" "afterSeconds" "scheduledAt")
                         '("title"))
    (error 'schedule-log-error
           :message "after schedule must contain exactly id, kind, title, prompt, afterSeconds, and scheduledAt"))
  (let ((after-seconds (js-get object "afterSeconds")))
    (unless (and (integerp after-seconds) (plusp after-seconds))
      (error 'schedule-log-error
             :message "afterSeconds must be a positive safe integer"))
    (%record-with :after
                  (decode-schedule-id (js-get object "id"))
                  (%decode-title object t)
                  (%decode-prompt "after" (js-get object "prompt"))
                  :after-seconds after-seconds
                  :scheduled-at (decode-instant (js-get object "scheduledAt")))))

(defun decode-at-record (object)
  "OBJECT decoded as a version-1 `at' record."
  (unless (%exact-keys-p object '("id" "kind" "prompt" "scheduledAt") '("title"))
    (error 'schedule-log-error
           :message "at schedule must contain exactly id, kind, title, prompt, and scheduledAt"))
  (%record-with :at
                (decode-schedule-id (js-get object "id"))
                (%decode-title object t)
                (%decode-prompt "at" (js-get object "prompt"))
                :scheduled-at (decode-instant (js-get object "scheduledAt"))))

(defun decode-every-record (object)
  "OBJECT decoded as a version-1 `every' record."
  (unless (%exact-keys-p object '("id" "kind" "prompt" "everySeconds" "scheduledAt") '("title"))
    (error 'schedule-log-error
           :message "every schedule must contain exactly id, kind, title, prompt, everySeconds, and scheduledAt"))
  (let ((every-seconds (js-get object "everySeconds")))
    (unless (and (integerp every-seconds)
                 (>= every-seconds +min-every-interval-seconds+))
      (error 'schedule-log-error
             :message (format nil "everySeconds must be a safe integer of at least ~a"
                              +min-every-interval-seconds+)))
    (%record-with :every
                  (decode-schedule-id (js-get object "id"))
                  (%decode-title object t)
                  (%decode-prompt "every" (js-get object "prompt"))
                  :every-seconds every-seconds
                  :scheduled-at (decode-instant (js-get object "scheduledAt")))))

(defun decode-legacy-schedule-record (object)
  "OBJECT decoded as one of the version-1 record shapes."
  (unless (consp object)
    (error 'schedule-log-error :message "schedule record must be an object"))
  (let ((kind (js-get object "kind")))
    (cond
      ((equal kind "after") (decode-after-record object))
      ((equal kind "at") (decode-at-record object))
      ((equal kind "every") (decode-every-record object))
      ((member kind '("daily" "weekly" "cron") :test #'equal)
       (error 'schedule-log-error
              :message (format nil "~(~a~) schedules need the calendar machinery this port has not ported yet"
                               kind)))
      (t (error 'schedule-log-error
                :message "v1 schedule kind must be \"after\", \"at\", or \"every\"")))))

(defun decode-schedule-record (object)
  "OBJECT decoded as a current record: a title is required."
  (let ((record (decode-legacy-schedule-record object)))
    (unless (getf record :title)
      (error 'schedule-log-error
             :message "title is required and must be non-empty after trimming."))
    record))

(defun decode-schedule-change (object)
  "OBJECT decoded as one version-1 `schedule/change' payload."
  (unless (consp object)
    (error 'schedule-log-error :message "schedule/change payload must be an object"))
  (unless (eql (js-get object "version") +schedule-change-version+)
    (error 'schedule-log-error :message "schedule/change version must be 1"))
  (let ((operation (js-get object "operation")))
    (cond
      ((equal operation "create")
       (unless (%exact-keys-p object '("version" "operation" "schedule"))
         (error 'schedule-log-error
                :message "schedule create must contain exactly version, operation, and schedule"))
       (list :version +schedule-change-version+ :operation :create
             :schedule (decode-legacy-schedule-record (js-get object "schedule"))))
      ((equal operation "delete")
       (unless (%exact-keys-p object '("version" "operation" "id"))
         (error 'schedule-log-error
                :message "schedule delete must contain exactly version, operation, and id"))
       (list :version +schedule-change-version+ :operation :delete
             :id (decode-schedule-id (js-get object "id"))))
      ((equal operation "dispatch")
       (cond
         ((%exact-keys-p object '("version" "operation" "id"))
          (list :version +schedule-change-version+ :operation :dispatch
                :id (decode-schedule-id (js-get object "id"))))
         ((%exact-keys-p object '("version" "operation" "id" "acceptedAt"))
          (list :version +schedule-change-version+ :operation :dispatch
                :id (decode-schedule-id (js-get object "id"))
                :accepted-at (decode-instant (js-get object "acceptedAt"))))
         (t (error 'schedule-log-error
                   :message "schedule dispatch must contain id and optional acceptedAt only"))))
      (t (error 'schedule-log-error
                :message "schedule/change operation must be create, delete, or dispatch")))))
