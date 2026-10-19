;;;; service.lisp --- the seam's contract
;;;;
;;;; Port of `jobs/jobs/tests/service.spec.ts'.  A minimal concrete registry, one
;;;; canned record, serves the abstract API; the registry behavior suite lives
;;;; with EIKONAL.HARNESS.JOBS.JOBS-LOCAL, exactly as upstream keeps it.  The invariant spec is
;;;; not ported — `@deepseek-ai/dsh-invariants' is recorded as not ported, so there
;;;; is nothing for the companion to register with.

(in-package #:eikonal.harness.jobs.jobs/tests)

(in-suite jobs-suite)

;;; ---------------------------------------------------------------------------
;;; The stub registry
;;; ---------------------------------------------------------------------------

(defun stub-snapshot (id)
  "The one canned record ID answers, spelled the way a live snapshot is."
  (list :id id
        :kind "bash"
        :label "sleep 60"
        :status :running
        :started-at 0
        :reported nil))

(defclass stub-job-registry (job-registry) ()
  (:documentation
   "A concrete registry over one canned record.  The Service Definition owns the
contract only (ids, snapshots, authorization-shaped signatures)."))

(defmethod job-registry-start ((registry stub-job-registry) spec)
  (declare (ignore registry))
  (funcall (job-start-run spec))
  (format nil "~a-1" (job-start-kind spec)))

(defmethod job-registry-list ((registry stub-job-registry) &optional caller)
  (declare (ignore registry caller))
  (list (stub-snapshot "bash-1")))

(defmethod job-registry-get ((registry stub-job-registry) id &optional caller)
  (declare (ignore registry caller))
  (stub-snapshot id))

(defmethod job-registry-read ((registry stub-job-registry) id &optional caller)
  (declare (ignore registry caller))
  (list :text "" :snapshot (stub-snapshot id)))

(defmethod job-registry-kill ((registry stub-job-registry)
                              id &optional caller reason)
  (declare (ignore registry id caller reason))
  :requested)

(defmethod job-registry-wait ((registry stub-job-registry)
                              id timeout-ms &optional caller signal)
  (declare (ignore registry timeout-ms caller signal))
  (stub-snapshot id))

(defmethod job-registry-on-job-done ((registry stub-job-registry) ctx listener)
  (declare (ignore registry ctx listener))
  (lambda () nil))

(defmethod job-registry-on-jobs-changed ((registry stub-job-registry) ctx listener)
  (declare (ignore registry ctx listener))
  (lambda () nil))

(defmethod job-registry-attach-controller ((registry stub-job-registry) ctx name)
  (declare (ignore registry ctx name))
  (lambda () nil))

(defclass second-job-registry (stub-job-registry) ()
  (:documentation "A second implementation, which the one-per-context rule refuses."))

(defun stub-spec ()
  "A producer declaration whose starter answers settled-ready hooks."
  (list :kind "bash"
        :label "sleep 60"
        :run (lambda ()
               (list :cancel (lambda (&optional reason) (declare (ignore reason)) nil)
                     :done (make-job-completion)))))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test a-concrete-subclass-registers-as-jobs-and-serves-the-abstract-api
  (let* ((ctx (cordis:make-context))
         (registry (make-instance 'stub-job-registry :ctx ctx)))
    (is (eq registry (cordis:context-get ctx +jobs-service-name+)))
    (let ((detach-controller (job-registry-attach-controller registry ctx "seam-test")))
      (let ((id (job-registry-start registry (stub-spec))))
        (is (equal "bash-1" id))
        (is (= 1 (length (job-registry-list registry))))
        (is (eq :running (job-snapshot-status (job-registry-get registry id))))
        (is (equal "" (job-read-text (job-registry-read registry id))))
        (is (eq :requested (job-registry-kill registry id)))
        (is (equal id (job-snapshot-id (job-registry-wait registry id 5))))
        (let ((detach-listener (job-registry-on-job-done registry ctx (lambda (s o) (declare (ignore s o)) nil))))
          (funcall detach-listener)
          (let ((detach-changes (job-registry-on-jobs-changed registry ctx (lambda (owner) (declare (ignore owner)) nil))))
            (funcall detach-changes)
            (funcall detach-controller)))))))

(test loading-a-second-implementation-refuses-one-jobs-service-per-context
  (let* ((ctx (cordis:make-context))
         (registry (make-instance 'stub-job-registry :ctx ctx)))
    (declare (ignore registry))
    (let ((condition (signalled-condition
                      (lambda () (make-instance 'second-job-registry :ctx ctx)))))
      (is (typep condition 'cordis:duplicate-service-error))
      (is (search "has been registered" (princ-to-string condition))))))

(test mounting-the-abstract-seam-directly-fails-loudly-at-load
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'job-registry)))
    (is (eq :failed (cordis:fiber-state fiber)))
    (is (signalled-with "abstract job registry seam; load an implementation such as @deepseek-ai/dsh-jobs-local"
                        (lambda () (cordis:fiber-await fiber))))
    ;; A refused load registers nothing.
    (is (null (cordis:context-get ctx +jobs-service-name+)))))
; ---------------------------------------------------------------------------
;;; The archive admission
;;;

(defclass snapshot-list-registry (stub-job-registry)
  ((snapshots :initarg :snapshots :initform '() :reader snapshot-list-registry-snapshots))
  (:documentation "A registry whose listing answers the snapshots it was given."))

(defmethod job-registry-list ((registry snapshot-list-registry) &optional caller)
  (declare (ignore caller))
  (snapshot-list-registry-snapshots registry))

(test only-unsettled-jobs-the-session-owns-are-reported
  (let* ((snapshots (list (list :id "bash-1" :owner-session "s1" :status :running :label "sleep 60")
                          (list :id "bash-2" :owner-session "s1" :status :stopping :label nil)
                          (list :id "bash-3" :owner-session "s1" :status :completed :label "done")
                          (list :id "bash-4" :owner-session "s2" :status :running :label "other")
                          (list :id "bash-5" :owner-session nil :status :running :label "unowned")))
         (registry (make-instance 'snapshot-list-registry
                                  :ctx (cordis:make-context)
                                  :snapshots snapshots)))
    (is (equal '("bash-1" "bash-2")
               (mapcar #'job-snapshot-id (running-jobs registry "s1"))))
    ;; The activity items name the job and, when it has one, its label.
    (is (equal '((:id "bash-1" :label "sleep 60") (:id "bash-2"))
               (job-activity-items registry "s1")))))
