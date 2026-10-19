;;;; fold.lisp --- the durable Schedule fold

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun one-shot (id)
  (list :id id :kind :after :scheduled-at "2024-01-02T03:04:05.000Z" :prompt "hi"))

(defun every-record (id &key (at "2024-01-02T03:04:05.000Z") (seconds 60))
  (list :id id :kind :every :scheduled-at at :every-seconds seconds :prompt "hi"))

(defun refusal-message (thunk)
  "The message of the SCHEDULE-LOG-ERROR THUNK raises, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (schedule-log-error (condition) (schedule-log-error-message condition))))

(test creates-append-in-order-and-remember-every-id
  (let ((fold (apply-schedule-changes
               (make-folded-schedules)
               (list (list :operation :create :schedule (one-shot "a"))
                     (list :operation :create :schedule (one-shot "b"))))))
    (is (equal '("a" "b")
               (mapcar (lambda (record) (getf record :id))
                       (folded-schedules-active fold))))
    (is (equal '("a" "b") (folded-schedules-seen-ids fold)))))

(test a-reused-id-is-refused
  (let ((message (refusal-message
                  (lambda ()
                    (apply-schedule-changes
                     (make-folded-schedules)
                     (list (list :operation :create :schedule (one-shot "a"))
                           (list :operation :create :schedule (one-shot "a"))))))))
    (is (search "was reused" message))))

(test an-inactive-target-is-refused
  (is (search "targets inactive id"
              (refusal-message
               (lambda ()
                 (apply-schedule-changes (make-folded-schedules)
                                         (list (list :operation :delete :id "ghost")))))))
  (is (search "targets inactive id"
              (refusal-message
               (lambda ()
                 (apply-schedule-changes (make-folded-schedules)
                                         (list (list :operation :dispatch :id "ghost"))))))))

(test a-one-shot-dispatch-removes-its-record
  (let ((fold (apply-schedule-changes
               (make-folded-schedules)
               (list (list :operation :create :schedule (one-shot "a"))
                     (list :operation :dispatch :id "a")))))
    (is (null (folded-schedules-active fold)))
    ;; The id stays used: a deleted record's id is never reused.
    (is (equal '("a") (folded-schedules-seen-ids fold)))))

(test a-fixed-rate-dispatch-moves-to-the-next-target
  (let* ((accepted "2024-01-02T03:04:05.000Z")
         (fold (apply-schedule-changes
                (make-folded-schedules)
                (list (list :operation :create :schedule (every-record "a"))
                      (list :operation :dispatch :id "a" :accepted-at accepted)))))
    (is (= 1 (length (folded-schedules-active fold))))
    (is (equal "2024-01-02T03:05:05.000Z"
               (getf (first (folded-schedules-active fold)) :scheduled-at)))))

(test a-dispatch-must-agree-with-its-rule
  (is (search "must not contain acceptedAt"
              (refusal-message
               (lambda ()
                 (apply-schedule-changes
                  (make-folded-schedules)
                  (list (list :operation :create :schedule (one-shot "a"))
                        (list :operation :dispatch :id "a"
                              :accepted-at "2024-01-02T03:04:05.000Z")))))))
  (is (search "must contain acceptedAt"
              (refusal-message
               (lambda ()
                 (apply-schedule-changes
                  (make-folded-schedules)
                  (list (list :operation :create :schedule (every-record "a"))
                        (list :operation :dispatch :id "a"))))))))

(test folding-events-skips-the-inherited-prefix
  (let* ((events (list (list :type :schedule/change
                             :data (list :operation :create
                                         :schedule (one-shot "inherited")))
                       (list :type :turn/start :data '())
                       (list :type :schedule/change
                             :data (list :operation :create
                                         :schedule (one-shot "own")))))
         (fold (fold-schedule-events events 1)))
    (is (equal '("own")
               (mapcar (lambda (record) (getf record :id))
                       (folded-schedules-active fold))))
    ;; An inherited count outside the log is refused.
    (is (not (null (refusal-message (lambda () (fold-schedule-events events 9))))))))

(test ids-are-allocated-around-every-used-one
  (is (equal "schedule-1" (allocate-schedule-id (make-folded-schedules))))
  (let ((fold (apply-schedule-changes
               (make-folded-schedules)
               (list (list :operation :create :schedule (one-shot "schedule-1"))))))
    (is (equal "schedule-2" (allocate-schedule-id fold))))
  (let ((fold (apply-schedule-changes
               (make-folded-schedules)
               (list (list :operation :create :schedule (one-shot "schedule-1"))
                     (list :operation :create :schedule (one-shot "schedule-3"))))))
    ;; The sequence starts past the used count, so a used candidate is skipped.
    (is (equal "schedule-4" (allocate-schedule-id fold)))))
