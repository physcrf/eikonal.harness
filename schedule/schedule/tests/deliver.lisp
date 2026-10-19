;;;; deliver.lisp --- delivering a pass

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun reminder-task (id session target &key (status :active) (kind :once))
  (list :session-id session :status status
        :record (list :id id :kind kind :prompt (format nil "do ~a" id)
                      :scheduled-at target)))

(defun delivery-deps (&key (resolve (lambda (session) session))
                           (flush-value t) (append-fails nil))
  ;; Cells, not variables: PUSH inside a closure rebinds the local, so the outer
  ;; binding would never see what was delivered.
  (let ((messages (list nil)) (commits (list nil)))
    ;; The accessors are functions: the cells fill in as deliveries happen.
    (list :messages (lambda () (car messages)) :commits (lambda () (car commits))
          :deps (list :resolve-session resolve
                      :append-message (lambda (session text)
                                        (when append-fails (error "append refused"))
                                        (let ((id (format nil "msg-~a" (length messages))))
                                          (push (list session text) (car messages))
                                          id))
                      :flush (lambda (session)
                               (declare (ignore session))
                               flush-value)
                      :commit (lambda (commitment) (push commitment (car commits)))))))

(test a-due-reminder-is-appended-and-committed
  (let* ((now (parse-offset-instant "2026-01-01T09:00:00Z"))
         (task (reminder-task "a" "session-1" "2026-01-01T09:00:00Z"))
         (harness (delivery-deps))
         (outcome (deliver-due-tasks (list task) now (getf harness :deps))))
    (is (= 1 (getf outcome :delivered)))
    (is (= 1 (getf outcome :groups)))
    (is (null (getf outcome :failed)))
    ;; One message, carrying the one-shot framing for this task.
    (is (= 1 (length (funcall (getf harness :messages)))))
    (is (search "[SCHEDULE REMINDER]" (second (first (funcall (getf harness :messages))))))
    ;; One commit: the task becomes inactive.
    (is (= 1 (length (funcall (getf harness :commits)))))
    (is (eq :inactive (getf (first (funcall (getf harness :commits))) :status)))))

(test a-refused-flush-keeps-the-timer-obligation
  (let* ((now (parse-offset-instant "2026-01-01T09:00:00Z"))
         (task (reminder-task "a" "session-1" "2026-01-01T09:00:00Z"))
         (harness (delivery-deps :flush-value nil))
         (outcome (deliver-due-tasks (list task) now (getf harness :deps))))
    ;; Nothing was committed, and the task is reported failed so the next pass retries it.
    (is (null (funcall (getf harness :commits))))
    (is (equal '("a") (getf outcome :failed)))
    (is (zerop (getf outcome :delivered)))))

(test an-unresolvable-session-is-a-failure-not-a-commit
  (let* ((now (parse-offset-instant "2026-01-01T09:00:00Z"))
         (task (reminder-task "a" "session-1" "2026-01-01T09:00:00Z"))
         (harness (delivery-deps :resolve (lambda (session)
                                            (declare (ignore session))
                                            (error "no such session"))))
         (outcome (deliver-due-tasks (list task) now (getf harness :deps))))
    (is (equal '("a") (getf outcome :failed)))
    (is (null (funcall (getf harness :commits))))
    (is (null (funcall (getf harness :messages))))))

(test a-failed-delivery-reports-its-reason
  (let* ((now (parse-offset-instant "2026-01-01T09:00:00Z"))
         (task (reminder-task "a" "session-1" "2026-01-01T09:00:00Z"))
         (harness (delivery-deps :flush-value nil))
         (reasons '())
         (deps (append (getf harness :deps)
                       (list :on-error (lambda (id condition)
                                         (push (list id (princ-to-string condition))
                                               reasons))))))
    (deliver-due-tasks (list task) now deps)
    ;; The failure names the task and why persistence refused it.
    (is (= 1 (length reasons)))
    (is (equal "a" (first (first reasons))))
    (is (search "did not acknowledge" (second (first reasons))))))

(test a-future-task-is-not-delivered
  (let* ((now (parse-offset-instant "2026-01-01T09:00:00Z"))
         (task (reminder-task "a" "session-1" "2027-01-01T09:00:00Z"))
         (harness (delivery-deps))
         (outcome (deliver-due-tasks (list task) now (getf harness :deps))))
    (is (zerop (getf outcome :delivered)))
    (is (null (funcall (getf harness :messages))))))
