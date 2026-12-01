;;;; host-service.lisp --- the host-wide Schedule service over the task store
;;;;
;;;; Port of the request handling `ScheduleService` exposes for management
;;;; (`packages/schedule/schedule/src/index.ts'): paged `list', `view', `catalog',
;;;; `create', and `edit' (update or delete by id).  Delivery scheduling and the
;;;; receipt history stay with the session runtime for now.
;;;;
;;;; Differences from the original:
;;;;   Values, not thrown expectations
;;;;     A missing task or a revision conflict answers a plist with `:code'
;;;;     (`:schedule-not-found', `:schedule-conflict'), which is what the tool layer
;;;;     renders; a malformed REQUEST still signals SCHEDULE-INPUT-ERROR.
;;;;   The catalogue is the whole store
;;;;     `catalog' answers every task; `list' is the paged, optionally active-only
;;;;     view over the same order.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +host-list-default-limit+ 20
  :test #'equalp
  :documentation "The page size a list request uses when it states none.")

(alexandria:define-constant +host-list-max-limit+ 100
  :test #'equalp
  :documentation "The largest page a list request may ask for.")

(defun %host-list-bounds (limit offset)
  (let ((limit (or limit +host-list-default-limit+))
        (offset (or offset 0)))
    (unless (and (integerp limit) (<= 1 limit +host-list-max-limit+))
      (error 'schedule-input-error
             :code :invalid-rule
             :message (format nil "list limit must be an integer from 1 through ~a."
                              +host-list-max-limit+)))
    (unless (and (integerp offset) (>= offset 0))
      (error 'schedule-input-error
             :code :invalid-rule
             :message "list offset must be a non-negative integer"))
    (values limit offset)))

(defun host-service-list (store &key active limit offset)
  "One page of STORE's tasks.

ACTIVE, when true, keeps only `:active' tasks; the default includes active, paused,
and ended tasks.  `:items' is a vector, and `:shown'/`:total'/`:limit'/`:offset'
are the paging facts the tool renders."
  (multiple-value-bind (limit offset) (%host-list-bounds limit offset)
    (let* ((all (coerce (schedule-store-list store) 'list))
           (matching (if active
                         (remove-if-not #'host-task-active-p all)
                         all))
           (total (length matching))
           (items (let ((rest (nthcdr offset matching)))
                    (coerce (if (> (length rest) limit)
                                (subseq rest 0 limit)
                                rest)
                            'vector))))
      (list :items items
            :shown (length items)
            :total total
            :limit limit
            :offset offset))))

(defun host-service-catalog (store)
  "Every task STORE holds, as a vector."
  (coerce (schedule-store-list store) 'vector))

(defun host-service-view (store id)
  "The task named ID, or a `:schedule-not-found' answer."
  (let ((task (schedule-store-get store id)))
    (if task
        (list :task task)
        (list :id id :code :schedule-not-found))))

(defun %host-next-id (store)
  "A fresh `schedule-N' id no task in STORE has used."
  (loop for sequence from 1
        for candidate = (format nil "schedule-~d" sequence)
        unless (schedule-store-get store candidate)
          return candidate))

(defun host-service-create (store &key id title prompt timing target now status
                                       creator-session-id)
  "Create and store one host task, answering it."
  (let ((task (make-host-task :id (or id (%host-next-id store))
                              :title title
                              :prompt prompt
                              :timing timing
                              :target target
                              :status status
                              :creator-session-id creator-session-id
                              :now now)))
    (schedule-store-put store task)))

(defun %host-patch (patch)
  "The editable keys in PATCH, refusing anything the record does not own."
  (loop for (key value) on patch by #'cddr
        unless (member key '(:title :prompt :timing :target :status) :test #'eq)
          do (error 'schedule-input-error
                    :code :invalid-rule
                    :message (format nil "patch does not accept ~s" key))
        collect key into keys
        collect value into values
        finally (return (list keys values))))

(defun host-service-edit (store request &key now)
  "Apply one `edit' REQUEST to STORE.

REQUEST carries `:id', `:action' (`:update' or `:delete'), and for an update the
`:patch' plist plus optional `:expected-revision'.  Answers the edited or deleted
task, or `:schedule-not-found'/`:schedule-conflict'."
  (let* ((id (getf request :id))
         (action (getf request :action))
         (task (and id (schedule-store-get store id))))
    (unless task
      (return-from host-service-edit (list :id id :code :schedule-not-found)))
    (case action
      (:delete
       (schedule-store-delete store id)
       (list :task task :deleted t))
      (:update
       (let ((patch (getf request :patch)))
         (when (null patch)
           (error 'schedule-input-error
                  :code :invalid-rule
                  :message "an update needs a patch"))
         (multiple-value-bind (keys values) (values-list (%host-patch patch))
           (handler-case
               (let ((edited (apply #'edit-host-task task
                                    :now now
                                    :expected-revision (getf request :expected-revision)
                                    (loop for key in keys
                                          for value in values
                                          append (list key value)))))
                 (schedule-store-put store edited)
                 (list :task edited))
             (schedule-input-error (condition)
               (if (eq (schedule-input-error-code condition) :schedule-conflict)
                   (list :id id :code :schedule-conflict
                         :message (schedule-input-error-message condition))
                   (error condition)))))))
      (t (error 'schedule-input-error
                :code :invalid-rule
                :message "edit action must be update or delete")))))
