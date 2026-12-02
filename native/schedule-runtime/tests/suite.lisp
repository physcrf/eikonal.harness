;;;; suite.lisp --- host-wide delivery

(in-package #:eikonal.harness.native.schedule-runtime/tests)

(def-suite schedule-runtime-suite :description "Host-wide schedule delivery.")

(in-suite schedule-runtime-suite)

(defun instant (text)
  (parse-offset-instant text))

(defun due-task (&rest overrides)
  (apply #'make-host-task
         (append overrides
                 (list :id "task-1"
                       :title "Task"
                       :prompt "run the task"
                       :timing (list :kind :rrule
                                     :rrule (format nil "DTSTART:20300101T000000Z~%RRULE:FREQ=DAILY"))
                       :target :this-session
                       :creator-session-id "s1"
                       :scheduled-at "2030-01-01T00:00:00.000Z"
                       :now 0))))

(defun make-runtime (&key tasks (now "2030-01-01T00:00:00.000Z") append-fn create-fn)
  (let* ((store (make-memory-schedule-store))
         (sessions (make-hash-table :test #'equal))
         (counter 0))
    (setf *seams* (list :store store :sessions sessions :appends '() :created '()))
    (let ((runtime
            (make-host-schedule-runtime
             :store store
             :now (let ((at (instant now))) (lambda () at))
             :sleep (lambda (ms) (declare (ignore ms)) nil)
             :session-get (lambda (id) (gethash id (getf *seams* :sessions)))
             :session-create
             (or create-fn
                 (lambda ()
                   (let ((session (session-create (format nil "new-~d" (incf counter)))))
                     (setf (getf *seams* :created)
                           (cons session (getf *seams* :created)))
                     session)))
             :append-fn
             (or append-fn
                 (lambda (session text)
                   (setf (getf *seams* :appends)
                         (cons (list (session-id session) text)
                               (getf *seams* :appends))))))))
      (dolist (task tasks)
        (schedule-store-put store task))
      runtime)))

(defun seams () *seams*)
(defun seam (key) (getf *seams* key))

(test due-tasks-skip-paused-ended-and-future
  (let* ((runtime (make-runtime
                   :tasks (list (due-task :id "due")
                                (due-task :id "paused" :status :paused)
                                (due-task :id "future"
                                          :scheduled-at "2031-01-01T00:00:00.000Z")
                                (due-task :id "ended" :status :ended))))
         (due (schedule-runtime-due-tasks runtime (instant "2030-01-01T00:00:00.000Z"))))
    (is (equal '("due") (mapcar (lambda (task) (getf task :id)) due)))))

(test a-tick-delivers-and-advances-a-daily-task
  (let* ((runtime (make-runtime :tasks (list (due-task))))
         (seams (seams))
         (store (getf seams :store))
         (sessions (getf seams :sessions)))
    (setf (gethash "s1" sessions) (session-create "s1"))
    (let ((result (schedule-runtime-tick runtime (instant "2030-01-01T00:00:00.000Z"))))
      (is (equal '(:due 1 :delivered 1 :failed nil) result)))
    (is (equal '(("s1" "run the task")) (getf seams :appends)))
    (let ((task (schedule-store-get store "task-1")))
      (is (eq :active (getf task :status)))
      (is (equal "2030-01-02T00:00:00.000Z" (getf task :scheduled-at)))
      (is (eql 1 (getf task :revision)))
      (is (equal "2030-01-01T00:00:00.000Z" (getf task :last-delivered-at))))))

(test a-one-shot-task-ends-after-its-delivery
  (let* ((task (due-task :timing (list :kind :after :after-seconds 60)))
         (runtime (make-runtime :tasks (list task)))
         (seams (seams))
         (store (getf seams :store)))
    (setf (gethash "s1" (getf seams :sessions)) (session-create "s1"))
    (schedule-runtime-tick runtime (instant "2030-01-01T00:00:00.000Z"))
    (let ((updated (schedule-store-get store "task-1")))
      (is (eq :ended (getf updated :status)))
      (is (equal "2030-01-01T00:00:00.000Z" (getf updated :scheduled-at))))))

(test a-failed-delivery-stays-due-and-is-reported
  (let* ((runtime (make-runtime
                   :tasks (list (due-task))
                   :append-fn (lambda (session text)
                                (declare (ignore session text))
                                (error "append failed"))))
         (store (getf (seams) :store)))
    (setf (gethash "s1" (getf (seams) :sessions)) (session-create "s1"))
    (let ((result (schedule-runtime-tick runtime (instant "2030-01-01T00:00:00.000Z"))))
      (is (equal '(:due 1 :delivered 0 :failed ("task-1")) result))
      (let ((task (schedule-store-get store "task-1")))
        (is (eq :active (getf task :status)))
        (is (eql 0 (getf task :revision)))))))

(test new-once-reuses-its-session-and-new-creates-each-time
  (let* ((runtime (make-runtime
                   :tasks (list (due-task :id "once" :target :new-once)
                                (due-task :id "each" :target :new))))
         (seams (seams))
         (store (getf seams :store)))
    (schedule-runtime-tick runtime (instant "2030-01-01T00:00:00.000Z"))
    (schedule-runtime-tick runtime (instant "2030-01-02T00:00:00.000Z"))
    (let ((once (schedule-store-get store "once"))
          (each (schedule-store-get store "each")))
      (is (equal "new-1" (getf once :target-session-id)))
      (is (not (equal (getf each :target-session-id) "new-1")))
      (is (= 3 (length (getf seams :created)))))))

(test the-service-wires-a-real-session-and-appends-a-user-message
  ;; The native service is mounted through the native host, as a composition
  ;; row mounts it: the Session store and the task store arrive as constructor
  ;; arguments, and activation builds the loop over them.
  (let* ((ctx (host:make-context))
         (store (make-memory-schedule-store)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (let* ((sessions (host:host-service
                      ctx eikonal.harness.native.session:+sessions-service-name+))
           (session (eikonal.harness.native.session:session-store-create sessions ctx "creator"))
           (service (make-schedule-runtime-service
                     :context ctx :store store :sessions sessions))
           (runtime nil))
      (host:context-mount-bundle ctx (list service) :provide nil)
      (setf runtime (schedule-runtime-service-runtime service))
      (schedule-store-put store
                          (due-task :creator-session-id "creator"))
      (schedule-runtime-tick runtime (instant "2030-01-01T00:00:00.000Z"))
      (let* ((events (coerce (session-events session 0 nil :decode nil) 'list))
             (message (find :user/message events :key #'event-type)))
        (is (not (null message)))
        (let ((content (eikonal.harness.native.llm:message-content
                        (event-data message))))
          (is (equal "run the task" (getf (aref content 0) :text))))))))

(defclass failing-store () ())

(defmethod eikonal.harness.native.schedule:schedule-store-list ((store failing-store))
  (declare (ignore store))
  (error "the task store is unavailable"))

(test a-background-tick-failure-is-a-typed-notification
  ;; A failure in the pass itself must not silently kill the loop: the typed
  ;; notification is observable, and the next interval runs.
  (let* ((notified nil)
         (sleeps 0)
         (runtime (make-host-schedule-runtime
                   :store (make-instance 'failing-store)
                   :sleep (lambda (ms)
                            (declare (ignore ms))
                            (incf sleeps)
                            (when (> sleeps 1)
                              (throw 'stop-loop :stopped))))))
    (is (eq :stopped
            (catch 'stop-loop
              (handler-bind ((schedule-runtime-tick-failed
                               (lambda (condition) (setf notified condition))))
                (eikonal.harness.native.schedule-runtime::%run-thread runtime))
              :stopped)))
    (is (typep notified 'schedule-runtime-tick-failed))
    (is (typep (schedule-runtime-tick-failed-cause notified) 'error))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests schedule-runtime-suite "Harness schedule runtime Common Lisp port")
