;;;; host-task.lisp --- one host task, and the store that keeps them
;;;;
;;;; Port of the host-task record and the thin storage seam the upgraded Schedule
;;;; service needs (`packages/schedule/schedule/src/{types,storage}.ts').  The
;;;; storage DOMAIN is not ported; this module defines the record shape and a
;;;; minimal store interface with an in-memory implementation, so the service and
;;;; the four tools can be built and tested before a durable adapter exists.
;;;;
;;;; Differences from the original:
;;;;   A plist, not a class
;;;;     A task is `(:ID … :TITLE … :PROMPT … :TIMING … :TARGET … :STATUS …
;;;;     :SCHEDULED-AT … :CREATED-AT … :UPDATED-AT … :REVISION …)'.
;;;;   The store is generic functions
;;;;     `SCHEDULE-STORE-LIST/GET/PUT/DELETE' are the seam; the in-memory store is
;;;;     the first implementation, and a durable adapter can implement the same
;;;;     four methods without changing the service.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +schedule-targets+ '(:this-session :new-once :new)
  :test #'equalp
  :documentation "Where a task's deliveries go: the creating Session, one new Session, or a new
Session per delivery.")

(alexandria:define-constant +schedule-statuses+ '(:active :paused :ended)
  :test #'equalp
  :documentation "The three statuses a host task can hold.")

(defun %task-error (code format-string &rest arguments)
  (error 'schedule-input-error
         :code code
         :message (apply #'format nil format-string arguments)))

(defun validate-schedule-target (target)
  "TARGET as one of +SCHEDULE-TARGETS+, defaulting to the creating Session when
it is absent."
  (let ((target (or target :this-session)))
    (unless (member target +schedule-targets+ :test #'eq)
      (%task-error :invalid-rule "target ~s is not one of ~s"
                   target +schedule-targets+))
    target))

(defun validate-schedule-status (status)
  (unless (member status +schedule-statuses+ :test #'eq)
    (%task-error :invalid-rule "status ~s is not one of ~s"
                 status +schedule-statuses+))
  status)

(defun %validate-task-id (id)
  (unless (and (stringp id) (plusp (length id)))
    (%task-error :invalid-rule "task id must be a non-empty string"))
  id)

(defun %format-now (now)
  (format-offset-instant now))

(defun make-host-task (&key id title prompt timing target status now creator-session-id
                            scheduled-at created-at updated-at revision)
  "One host task, validated.

TITLE and PROMPT go through the shipped validators, TIMING through NORMALIZE-TIMING,
and the first target through TIMING-FIRST-TARGET when SCHEDULED-AT is absent.  NOW
is epoch milliseconds and stamps the creation."
  (unless (integerp now)
    (%task-error :invalid-rule "now is required to stamp a task"))
  (let ((timing (normalize-timing timing)))
    (list :id (%validate-task-id id)
          :title (schedule-title title)
          :prompt (%normalized-prompt prompt)
          :timing timing
          :target (validate-schedule-target target)
          :creator-session-id creator-session-id
          :status (validate-schedule-status (or status :active))
          :scheduled-at (or scheduled-at (timing-first-target timing now))
          :created-at (or created-at (%format-now now))
          :updated-at (or updated-at (%format-now now))
          :revision (or revision 0))))

(defun host-task-scheduled-at (task)
  (getf task :scheduled-at))

(defun host-task-active-p (task)
  (eq (getf task :status) :active))

(defun host-task-revision (task)
  (getf task :revision))

(defun %same-timing-p (left right)
  ;; NORMALIZE-TIMING orders the keys, so an equal plist means the same timing.
  (equal left right))

(defun edit-host-task (task &key title prompt timing target status now expected-revision)
  "TASK with the supplied fields replaced, answering the new task.

EXPECTED-REVISION, when supplied, must equal TASK's revision or the edit refuses
with `:schedule-conflict' (the read revision the caller handled).  A timing change
recomputes the target from NOW; a pause or resume only changes the status."
  (when (and expected-revision (/= expected-revision (host-task-revision task)))
    (%task-error :schedule-conflict
                 "task ~s changed since revision ~s" (getf task :id) expected-revision))
  (let* ((now (or now 0))
         (old-timing (getf task :timing))
         (new-timing (and timing (normalize-timing timing)))
         (timing-changed (and new-timing (not (%same-timing-p old-timing new-timing))))
         (edited (copy-list task)))
    (when title (setf (getf edited :title) (schedule-title title)))
    (when prompt (setf (getf edited :prompt) (%normalized-prompt prompt)))
    (when target (setf (getf edited :target) (validate-schedule-target target)))
    (when status (setf (getf edited :status) (validate-schedule-status status)))
    (when timing-changed
      (setf (getf edited :timing) new-timing
            (getf edited :scheduled-at) (timing-first-target new-timing now)))
    (setf (getf edited :updated-at) (%format-now now)
          (getf edited :revision) (1+ (host-task-revision task)))
    edited))

;;; ---------------------------------------------------------------------------
;;; The store seam
;;; ---------------------------------------------------------------------------

(defgeneric schedule-store-list (store)
  (:documentation
   "Every task STORE holds, in insertion order.  Paging belongs to the service.")
  (:method ((store t))
    (declare (ignore store))
    (%unimplemented-store 'list)))

(defgeneric schedule-store-get (store id)
  (:documentation "The task named ID, or NIL.")
  (:method ((store t) id)
    (declare (ignore store id))
    (%unimplemented-store 'get)))

(defgeneric schedule-store-put (store task)
  (:documentation
   "Store TASK, replacing a task with the same id and keeping insertion order.")
  (:method ((store t) task)
    (declare (ignore store task))
    (%unimplemented-store 'put)))

(defgeneric schedule-store-delete (store id)
  (:documentation "Remove ID, answering whether a task was removed.")
  (:method ((store t) id)
    (declare (ignore store id))
    (%unimplemented-store 'delete)))

(defun %unimplemented-store (operation)
  (error 'schedule-log-error
         :message (format nil "This schedule store does not implement ~a." operation)))

(defclass memory-schedule-store ()
  ((tasks :initform (make-hash-table :test #'equal) :reader %tasks)
   (order :initform '() :accessor %order))
  (:documentation
   "The in-memory store: insertion-ordered, replacing by id in place."))

(defun make-memory-schedule-store ()
  "An empty in-memory schedule store."
  (make-instance 'memory-schedule-store))

(defmethod schedule-store-list ((store memory-schedule-store))
  (loop for id in (%order store)
        for task = (gethash id (%tasks store))
        when task collect task))

(defmethod schedule-store-get ((store memory-schedule-store) id)
  (gethash id (%tasks store)))

(defmethod schedule-store-put ((store memory-schedule-store) task)
  (let ((id (getf task :id)))
    (unless (gethash id (%tasks store))
      (setf (%order store) (append (%order store) (list id))))
    (setf (gethash id (%tasks store)) task)
    task))

(defmethod schedule-store-delete ((store memory-schedule-store) id)
  (let ((present (not (null (gethash id (%tasks store))))))
    (remhash id (%tasks store))
    (setf (%order store) (remove id (%order store) :test #'equal))
    present))
