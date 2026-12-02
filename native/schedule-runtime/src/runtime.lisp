;;;; runtime.lisp --- one tick of host-wide schedule delivery
;;;;
;;;; Port of the host-task half of `packages/schedule/schedule/src/index.ts': the
;;;; pass that delivers due tasks and advances each to its next occurrence.  The
;;;; clock, the sleep, the Session lookups, and the append are injected seams, the
;;;; same reading the driver takes, so a test can run a schedule without
;;;; waiting.
;;;;
;;;; Differences from the original:
;;;;   One tick, and an optional thread
;;;;     `SCHEDULE-RUNTIME-TICK' is the whole pass and is what tests call;
;;;;     `SCHEDULE-RUNTIME-START' only repeats it on a background thread, because
;;;;     this port has no shared event loop.
;;;;   A failed delivery stays due
;;;;     The task is not advanced when its append fails; the next tick retries,
;;;;     and the failure is reported in the tick's answer.

(in-package #:eikonal.harness.native.schedule-runtime)

(define-condition schedule-runtime-error (error)
  ((message :initarg :message :reader schedule-runtime-error-message))
  (:report (lambda (condition stream)
             (write-string (schedule-runtime-error-message condition) stream))))

(define-condition schedule-runtime-tick-failed (condition)
  ((cause :initarg :cause :reader schedule-runtime-tick-failed-cause))
  (:documentation
   "One background tick failed outside the per-task delivery guard.

SCHEDULE-RUNTIME-TICK contains a failed delivery and reports it in `:failed';
this condition is for a failure in the pass itself (the store, the clock, the
loop's own bookkeeping).  It is a CONDITION, not an ERROR, because the
background loop must survive to the next interval.  SIGNAL makes it observable
to a handler-bind; without one the loop keeps running and retries next pass.")
  (:report (lambda (condition stream)
             (format stream "schedule runtime tick failed: ~a"
                     (schedule-runtime-tick-failed-cause condition)))))

(defstruct (host-schedule-runtime
            (:constructor %make-host-schedule-runtime
                (&key store now sleep interval-ms
                      session-get session-create append-fn)))
  "One host-wide delivery loop, over injected seams.

STORE holds host tasks; NOW answers epoch milliseconds; SLEEP waits milliseconds.
SESSION-GET resolves a Session id to a live Session, SESSION-CREATE makes a new one
for a `new'/`new_once' target, and APPEND-FN appends one delivered prompt."
  (store nil)
  (now (lambda () 0))
  (sleep (lambda (ms) (declare (ignore ms)) nil))
  (interval-ms 1000)
  (session-get nil)
  (session-create nil)
  (append-fn nil)
  (disposed-p nil)
  (thread nil)
  (passes 0))

(defun make-host-schedule-runtime (&rest arguments)
  "The public constructor for HOST-SCHEDULE-RUNTIME."
  (apply #'%make-host-schedule-runtime arguments))

(defun %runtime-error (format-string &rest arguments)
  (error 'schedule-runtime-error
         :message (apply #'format nil format-string arguments)))

(defun schedule-runtime-due-tasks (runtime now)
  "The active tasks whose `scheduled-at' has passed, in store order."
  (let ((due '()))
    (dolist (task (schedule-store-list (host-schedule-runtime-store runtime)) due)
      (when (and (eq (getf task :status) :active)
                 (<= (parse-offset-instant (getf task :scheduled-at)) now))
        (push task due)))
    (nreverse due)))

(defun %recurring-timing-p (timing)
  (member (getf timing :kind) '(:every :daily :weekly :cron :rrule) :test #'eq))

(defun schedule-runtime-next-target (task now)
  "TASK's next explicit-offset target after its `scheduled-at', or NIL.

NOW is the delivery instant the legacy resolvers take as `acceptedAt'.  One-shot
timings (`after', `at') answer NIL, which ends the task."
  (let ((timing (getf task :timing))
        (current (getf task :scheduled-at)))
    (when (or (null current) (not (%recurring-timing-p timing)))
      (return-from schedule-runtime-next-target nil))
    (case (getf timing :kind)
      (:rrule
       (let* ((rule (parse-rrule (getf timing :rrule)))
              (next (rrule-next-occurrence rule (parse-offset-instant current))))
         (and next (format-offset-instant next))))
      (t
       (let ((record (append timing (list :scheduled-at current))))
         (handler-case
             (getf (resolve-recurring-occurrence record now) :next-scheduled-at)
           (error () nil)))))))

(defun %resolve-target (runtime task)
  "The Session TASK delivers to, and the target id a `new_once' records.

Answers `(VALUES SESSION TARGET-ID)'.  A `this_session' target needs the stored
creator; `new_once' reuses the Session it created on the first delivery; `new'
creates one for every delivery."
  (let ((target (getf task :target))
        (get (host-schedule-runtime-session-get runtime))
        (create (host-schedule-runtime-session-create runtime)))
    (case target
      (:this-session
       (let ((creator (getf task :creator-session-id)))
         (unless creator
           (%runtime-error "task ~a has no creator Session to deliver to"
                           (getf task :id)))
         (let ((session (and get (funcall get creator))))
           (unless session
             (%runtime-error "task ~a: creator Session ~a is not live"
                             (getf task :id) creator))
           (values session creator))))
      (:new-once
       (let ((existing (getf task :target-session-id)))
         (if existing
             (let ((session (and get (funcall get existing))))
               (unless session
                 (%runtime-error "task ~a: target Session ~a is not live"
                                 (getf task :id) existing))
               (values session existing))
             (progn
               (unless create
                 (%runtime-error "task ~a needs a Session creator for target new_once"
                                 (getf task :id)))
               (let ((session (funcall create)))
                 (values session (session-id session)))))))
      (:new
       (unless create
         (%runtime-error "task ~a needs a Session creator for target new"
                         (getf task :id)))
       (let ((session (funcall create)))
         (values session (session-id session))))
      (t (%runtime-error "task ~a has unknown target ~s" (getf task :id) target)))))

(defun %advance-task (runtime task now target-id)
  "TASK after one successful delivery, stored again by the caller."
  (let* ((next (schedule-runtime-next-target task now))
         (updated (copy-list task)))
    (setf (getf updated :last-delivered-at) (format-offset-instant now)
          (getf updated :updated-at) (format-offset-instant now)
          (getf updated :revision) (1+ (getf task :revision))
          (getf updated :status) (if next :active :ended))
    (when next
      (setf (getf updated :scheduled-at) next))
    (when (member (getf task :target) '(:new-once :new) :test #'eq)
      (setf (getf updated :target-session-id) target-id))
    updated))

(defun schedule-runtime-deliver (runtime task now)
  "Deliver TASK once and advance it, answering the updated task."
  (let ((append-fn (host-schedule-runtime-append-fn runtime)))
    (unless append-fn
      (%runtime-error "the schedule runtime has no append seam"))
    (multiple-value-bind (session target-id) (%resolve-target runtime task)
      (funcall append-fn session (getf task :prompt))
      (let ((updated (%advance-task runtime task now target-id)))
        (schedule-store-put (host-schedule-runtime-store runtime) updated)
        updated))))

(defun schedule-runtime-tick (runtime &optional now)
  "Run one delivery pass, answering `(:due N :delivered N :failed IDS)'.

A failed delivery leaves its task untouched and due, so the next tick retries it."
  (let* ((now (or now (funcall (host-schedule-runtime-now runtime))))
         (due (schedule-runtime-due-tasks runtime now))
         (delivered 0)
         (failed '()))
    (incf (host-schedule-runtime-passes runtime))
    (dolist (task due)
      (handler-case
          (progn (schedule-runtime-deliver runtime task now) (incf delivered))
        (error () (push (getf task :id) failed))))
    (list :due (length due) :delivered delivered :failed (nreverse failed))))

(defun %run-thread (runtime)
  (loop while (not (host-schedule-runtime-disposed-p runtime))
        do (funcall (host-schedule-runtime-sleep runtime)
                    (host-schedule-runtime-interval-ms runtime))
           (unless (host-schedule-runtime-disposed-p runtime)
             (handler-case (schedule-runtime-tick runtime)
               (error (condition)
                 (signal 'schedule-runtime-tick-failed :cause condition))))))

(defun schedule-runtime-start (runtime)
  "Start the background loop, answering RUNTIME.  Idempotent."
  (unless (host-schedule-runtime-thread runtime)
    (setf (host-schedule-runtime-thread runtime)
          (sb-thread:make-thread (lambda () (%run-thread runtime))
                                 :name "schedule-runtime")))
  runtime)

(defun schedule-runtime-stop (runtime)
  "Stop the background loop and wait for it, answering RUNTIME.  Idempotent."
  (setf (host-schedule-runtime-disposed-p runtime) t)
  (let ((thread (host-schedule-runtime-thread runtime)))
    (when (and thread (sb-thread:thread-alive-p thread))
      (sb-thread:join-thread thread)))
  (setf (host-schedule-runtime-thread runtime) nil)
  runtime)

(defun %append-scheduled (session text)
  "Append TEXT to SESSION as a scheduled message from the user."
  (session-append session :user/message
                  (create-user-message (vector (list :type :text :text text))
                                       (list :kind :user))
                  :surface-op :append))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service schedule-runtime-service
    (:documentation
     "The host-wide delivery loop over an injected task store and Session store.

CONTEXT is the registration context, passed to the Session store when a `new' or
`new_once' target needs a Session; SESSIONS is the Session store instance; STORE
is the task store, or DIRECTORY names the directory whose file-backed store the
service opens.  INTERVAL-MS is the background loop's sleep, and the clock, the
sleep, and the append are the same seams the struct takes.

ACTIVATE constructs HOST-SCHEDULE-RUNTIME over those seams and keeps the
disposer that stops it; DEACTIVATE runs the disposers in reverse.  START and STOP
remain separate entry points, because a deployment may mount the service and
drive TICK itself; START is what a live composition calls after ACTIVATE.")
  ((context :initarg :context :reader schedule-runtime-service-context)
   (sessions :initarg :sessions :reader schedule-runtime-service-sessions)
   (store :initarg :store :initform nil :accessor schedule-runtime-service-store)
   (directory :initarg :directory :initform nil
              :reader schedule-runtime-service-directory)
   (interval-ms :initarg :interval-ms :initform 1000
                :reader schedule-runtime-service-interval-ms)
   (runtime :initform nil :accessor schedule-runtime-service-runtime)
   (disposers :initform '() :accessor schedule-runtime-service-disposers)))

(defun %service-store (service)
  "SERVICE's task store: the constructor instance, the directory's file store, or
a fresh in-memory store."
  (or (schedule-runtime-service-store service)
      (let ((directory (schedule-runtime-service-directory service)))
        (when directory
          (make-file-schedule-store directory)))
      (make-memory-schedule-store)))

(defmethod activate ((service schedule-runtime-service))
  "Construct SERVICE's delivery loop over the injected seams.

The disposer list starts with the loop's stop, which DEACTIVATE runs in reverse;
the loop thread itself starts only through SCHEDULE-RUNTIME-SERVICE-START, so a
mounted service that is driven by TICK spawns nothing."
  (let* ((context (schedule-runtime-service-context service))
         (sessions (schedule-runtime-service-sessions service))
         (store (%service-store service))
         (runtime
           (%make-host-schedule-runtime
            :store store
            :now #'cosmokit:now-milliseconds
            :sleep (lambda (ms) (sleep (/ ms 1000)))
            :interval-ms (schedule-runtime-service-interval-ms service)
            :session-get (lambda (id) (session-store-get sessions id))
            :session-create (lambda ()
                              (session-store-create
                               sessions context
                               (format nil "scheduled-~a" (random-uuid))))
            :append-fn #'%append-scheduled)))
    (setf (schedule-runtime-service-store service) store
          (schedule-runtime-service-runtime service) runtime
          (schedule-runtime-service-disposers service)
          (list (lambda () (schedule-runtime-stop runtime))))
    service))

(defmethod deactivate ((service schedule-runtime-service))
  "Stop SERVICE's loop and drop the runtime, safe after a partial ACTIVATE."
  (dolist (dispose (reverse (schedule-runtime-service-disposers service)))
    (funcall dispose))
  (setf (schedule-runtime-service-disposers service) '()
        (schedule-runtime-service-runtime service) nil)
  (values))

(defun schedule-runtime-service-start (service)
  "Start SERVICE's background loop, answering SERVICE.  Idempotent.

A service that has not been activated signals rather than growing a runtime the
service does not own."
  (let ((runtime (schedule-runtime-service-runtime service)))
    (unless runtime
      (error 'schedule-runtime-error
             :message "the schedule runtime service has not been activated"))
    (schedule-runtime-start runtime)
    service))

(defun schedule-runtime-service-stop (service)
  "Stop SERVICE's background loop, answering SERVICE.  Idempotent."
  (let ((runtime (schedule-runtime-service-runtime service)))
    (when runtime
      (schedule-runtime-stop runtime)))
  service)
