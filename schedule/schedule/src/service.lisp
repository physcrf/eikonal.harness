;;;; service.lisp --- the decisions the Schedule service makes around its tables
;;;;
;;;; Port of the request handling in `packages/schedule/schedule/src/index.ts' that
;;;; is independent of the storage and Session machinery: the history request's
;;;; bound, the list ordering, and the task-binding lookup.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +max-history-limit+ 100
  :test #'equalp
  :documentation "The largest delivery-history page a request may ask for.")

(defun validate-history-request (request)
  "REQUEST validated as a delivery-history request, answering it."
  (let ((limit (getf request :limit)))
    (unless (and (integerp limit) (<= 1 limit +max-history-limit+))
      (error 'schedule-input-error
             :code :invalid-rule
             :message (format nil "Delivery history limit must be a safe integer from 1 through ~a."
                              +max-history-limit+)))
    request))

(defun list-order (views)
  "VIEWS ordered as the list answers them: target first, then id."
  (sort (copy-list views)
        (lambda (left right)
          (let ((left-at (getf left :scheduled-at))
                (right-at (getf right :scheduled-at)))
            (if (equal left-at right-at)
                (string< (getf left :id) (getf right :id))
                (string< left-at right-at))))))

(defun history-result (request task retention)
  "The history REQUEST answers for TASK.

A task that is absent, or bound to another session, is `:schedule-not-found': the
request's session binding is what makes a task readable."
  (cond
    ((null task)
     (list :id (getf request :id) :code :schedule-not-found))
    ((not (equal (getf task :session-id) (getf request :session-id)))
     (list :id (getf request :id) :code :schedule-not-found))
    (t (delivery-history-page task request retention))))

(defun owned-task-p (task session-id)
  "Whether TASK belongs to SESSION-ID.

A task bound to a Session a delegated child owns stays deletable even though creation
and timing edits refuse that binding, so a task stored before that rule existed
remains removable."
  (and task (equal (getf task :session-id) session-id)))
