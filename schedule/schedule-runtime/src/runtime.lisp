;;;; runtime.lisp --- one tick of host-wide schedule delivery
;;;;
;;;; Port of the host-task half of `packages/schedule/schedule/src/index.ts': the
;;;; pass that delivers due tasks and advances each to its next occurrence.  The
;;;; clock, the sleep, the Session lookups, and the append are injected seams, the
;;;; same reading the legacy driver takes, so a test can run a schedule without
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

(in-package #:eikonal.harness.schedule.schedule-runtime)

(define-condition schedule-runtime-error (error)
  ((message :initarg :message :reader schedule-runtime-error-message))
  (:report (lambda (condition stream)
             (write-string (schedule-runtime-error-message condition) stream))))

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
               (error () nil)))))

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

(defun install-schedule-runtime (ctx &key store directory (interval-ms 1000)
                                      (stop-on-dispose t))
  "Build a runtime over CTX's Session store, and a store from DIRECTORY or STORE.

DIRECTORY, when supplied, opens a file-backed task store; otherwise STORE is used
(an empty in-memory store by default).  When STOP-ON-DISPOSE is true the runtime is
stopped by CTX's fiber, so an unloaded composition stops delivering."
  (let* ((sessions (cordis:context-get ctx +sessions-service-name+))
         (store (or store
                    (and directory (make-file-schedule-store directory))
                    (make-memory-schedule-store)))
         (runtime
           (%make-host-schedule-runtime
            :store store
            :now #'cosmokit:now-milliseconds
            :sleep (lambda (ms) (sleep (/ ms 1000)))
            :interval-ms interval-ms
            :session-get (lambda (id) (session-store-get sessions id))
            :session-create (lambda ()
                              (session-store-create sessions ctx
                                                    (format nil "scheduled-~a" (random-uuid))))
            :append-fn #'%append-scheduled)))
    (when stop-on-dispose
      (cordis:context-effect ctx
                             (lambda ()
                               (lambda () (schedule-runtime-stop runtime)))
                             "schedule-runtime.stop"))
    runtime))
