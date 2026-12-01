;;;; file-store.lisp --- one JSON file holding the Host's scheduled tasks
;;;;
;;;; Port of the durable half of `packages/schedule/schedule/src/storage.ts' that
;;;; the host-task upgrade needs: versioned host-task records, read on open and
;;;; rewritten on every change.  The upstream unit format (SQLite/JSONL domain) is
;;;; not carried; this adapter keeps one JSON document and states its version, so a
;;;; later adapter can replace it without changing the SERVICE.
;;;;
;;;; Differences from the original:
;;;;   Version 1 is read, version 2 is written
;;;;     A version-1 document holds the old session-bound
;;;;     `{sessionId, record, status}' entries; each becomes a host task delivered to
;;;;     its own Session (`:this-session').  An unknown version is refused rather
;;;;     than guessed at.
;;;;   One document, atomic replacement
;;;;     Every mutation rewrites `<dir>/schedule.json' through a temporary file and
;;;;     a rename, so a crash leaves the previous document intact.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +file-store-version+ 2
  :test #'equalp
  :documentation "The document version this adapter writes.")

(alexandria:define-constant +file-store-name+ "schedule.json"
  :test #'equalp
  :documentation "The document name inside the store directory.")

(defclass file-schedule-store ()
  ((directory :initarg :directory :reader file-schedule-store-directory)
   (tasks :initform (make-hash-table :test #'equal) :reader %tasks)
   (order :initform '() :accessor %order))
  (:documentation
   "A schedule store persisted as one JSON document under DIRECTORY."))

(defun %file-path (store)
  (merge-pathnames +file-store-name+ (file-schedule-store-directory store)))

(defun %json-value (value &key (default nil))
  (handler-case (json-parse value)
    (error () default)))

(defun %timing->json (timing)
  "TIMING as the JSON object the document stores."
  (let ((kind (getf timing :kind)))
    (append
     (list "kind" (string-downcase (symbol-name kind)))
     (case kind
       (:after (list "afterSeconds" (getf timing :after-seconds)))
       (:at (list "at" (getf timing :at)))
       (:every (list "everySeconds" (getf timing :every-seconds)))
       (:daily (list "time" (getf timing :time)
                     "timeZone" (getf timing :time-zone)))
       (:weekly (list "time" (getf timing :time)
                      "timeZone" (getf timing :time-zone)
                      "weekdays" (getf timing :weekdays)))
       (:cron (list "expression" (getf timing :expression)
                    "timeZone" (getf timing :time-zone)))
       (:rrule (list "rrule" (getf timing :rrule)))
       (t (error 'schedule-log-error
                 :message (format nil "cannot store timing ~s" kind)))))))

(defun %json->timing (object)
  (let ((kind (intern (string-upcase (json-object-field object "kind")) :keyword)))
    (case kind
      (:after (list :kind :after :after-seconds (json-object-field object "afterSeconds")))
      (:at (list :kind :at :at (json-object-field object "at")))
      (:every (list :kind :every :every-seconds (json-object-field object "everySeconds")))
      (:daily (list :kind :daily
                    :time (json-object-field object "time")
                    :time-zone (json-object-field object "timeZone")))
      (:weekly (list :kind :weekly
                     :time (json-object-field object "time")
                     :time-zone (json-object-field object "timeZone")
                     :weekdays (map 'vector #'identity (json-object-field object "weekdays"))))
      (:cron (list :kind :cron
                   :expression (json-object-field object "expression")
                   :time-zone (json-object-field object "timeZone")))
      (:rrule (list :kind :rrule :rrule (json-object-field object "rrule")))
      (t (error 'schedule-log-error
                :message (format nil "stored timing ~s is not known" kind))))))

(defun %target-name (target)
  (case target
    (:this-session "this_session")
    (:new-once "new_once")
    (:new "new")
    (t (string-downcase (symbol-name target)))))

(defun %name-target (name)
  (cond ((equal name "this_session") :this-session)
        ((equal name "new_once") :new-once)
        ((equal name "new") :new)
        (t (error 'schedule-log-error
                  :message (format nil "stored target ~s is not known" name)))))

(defun %task->json (task)
  "TASK as the JSON object the document stores."
  (list "id" (getf task :id)
        "title" (getf task :title)
        "prompt" (getf task :prompt)
        "timing" (%timing->json (getf task :timing))
        "target" (%target-name (getf task :target))
        "creatorSessionId" (getf task :creator-session-id)
        "status" (string-downcase (symbol-name (getf task :status)))
        "scheduledAt" (getf task :scheduled-at)
        "createdAt" (getf task :created-at)
        "updatedAt" (getf task :updated-at)
        "revision" (getf task :revision)))

(defun %json->task (object)
  (make-host-task
   :id (json-object-field object "id")
   :title (json-object-field object "title")
   :prompt (json-object-field object "prompt")
   :timing (%json->timing (json-object-field object "timing"))
   :target (%name-target (json-object-field object "target"))
   :creator-session-id (json-object-field object "creatorSessionId")
   :status (intern (string-upcase (json-object-field object "status")) :keyword)
   :scheduled-at (json-object-field object "scheduledAt")
   :created-at (json-object-field object "createdAt")
   :updated-at (json-object-field object "updatedAt")
   :revision (json-object-field object "revision")
   :now 0))

(defun %legacy-record->task (entry)
  "One version-1 `{sessionId, record, status}' ENTRY as a host task.

The legacy reminder's timing comes from its record's kind; its delivery stays in
the Session it was created for."
  (let* ((record (json-object-field entry "record"))
         (kind (intern (string-upcase (json-object-field record "kind")) :keyword))
         (timing
           (case kind
             (:after (list :kind :after
                           :after-seconds (json-object-field record "afterSeconds")))
             (:at (list :kind :at :at (json-object-field record "at")))
             (:every (list :kind :every
                           :every-seconds (json-object-field record "everySeconds")))
             (:daily (list :kind :daily
                           :time (json-object-field record "time")
                           :time-zone (json-object-field record "timeZone")))
             (:weekly (list :kind :weekly
                            :time (json-object-field record "time")
                            :time-zone (json-object-field record "timeZone")
                            :weekdays (json-object-field record "weekdays")))
             (:cron (list :kind :cron
                          :expression (json-object-field record "expression")
                          :time-zone (json-object-field record "timeZone")))
             (:rrule (list :kind :rrule :rrule (json-object-field record "rrule")))
             (t (error 'schedule-log-error
                       :message (format nil "legacy schedule kind ~s is not known" kind))))))
    (make-host-task
     :id (json-object-field record "id")
     :title (or (json-object-field record "title")
                (json-object-field record "id"))
     :prompt (json-object-field record "prompt")
     :timing timing
     :target :this-session
     :status (if (equal (json-object-field entry "status") "active") :active :ended)
     :scheduled-at (json-object-field record "scheduledAt")
     :now 0)))

(defun %load-document (store)
  "Read the document at STORE's path into its tables, or leave them empty."
  (let ((path (%file-path store)))
    (unless (probe-file path)
      (return-from %load-document nil))
    (let* ((document (%json-value (uiop:read-file-string path)))
           (version (json-object-field document "version")))
      (cond
        ((eql version +file-store-version+)
         (let ((tasks (json-object-field document "tasks")))
           (loop for index from 0 below (length tasks)
                 for object = (if (vectorp tasks) (aref tasks index) (nth index tasks))
                 for task = (%json->task object)
                 do (setf (gethash (getf task :id) (%tasks store)) task)
                    (setf (%order store) (append (%order store) (list (getf task :id)))))))
        ((eql version 1)
         (let ((entries (json-object-field document "entries")))
           (loop for index from 0 below (length entries)
                 for entry = (if (vectorp entries) (aref entries index) (nth index entries))
                 for task = (%legacy-record->task entry)
                 do (setf (gethash (getf task :id) (%tasks store)) task)
                    (setf (%order store) (append (%order store) (list (getf task :id)))))))
        (t (error 'schedule-log-error
                  :message (format nil
                                   "schedule store version ~s is not readable by this build"
                                   version)))))))

(defun %save-document (store)
  "Rewrite STORE's document atomically."
  (let* ((path (%file-path store))
         (temporary (merge-pathnames (format nil "~a.tmp" +file-store-name+)
                                     (file-schedule-store-directory store)))
         (tasks (map 'vector #'%task->json (schedule-store-list store))))
    (ensure-directories-exist path)
    (with-open-file (stream temporary :direction :output :if-exists :supersede
                                      :external-format :utf-8)
      (write-string (json-stringify (list "version" +file-store-version+
                                          "tasks" tasks))
                    stream))
    (rename-file temporary path))
  (values))

(defun make-file-schedule-store (directory)
  "Open the schedule store under DIRECTORY, reading an existing document."
  (let ((store (make-instance 'file-schedule-store
                              :directory (uiop:ensure-directory-pathname directory))))
    (%load-document store)
    store))

(defmethod schedule-store-list ((store file-schedule-store))
  (loop for id in (%order store)
        for task = (gethash id (%tasks store))
        when task collect task))

(defmethod schedule-store-get ((store file-schedule-store) id)
  (gethash id (%tasks store)))

(defmethod schedule-store-put ((store file-schedule-store) task)
  (let ((id (getf task :id)))
    (unless (gethash id (%tasks store))
      (setf (%order store) (append (%order store) (list id))))
    (setf (gethash id (%tasks store)) task)
    (%save-document store)
    task))

(defmethod schedule-store-delete ((store file-schedule-store) id)
  (let ((present (not (null (gethash id (%tasks store))))))
    (remhash id (%tasks store))
    (setf (%order store) (remove id (%order store) :test #'equal))
    (when present (%save-document store))
    present))
