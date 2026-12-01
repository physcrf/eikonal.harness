;;;; service.lisp --- the seam's contract
;;;;
;;;; Port of `jobs/jobs/tests/service.spec.ts'.  A minimal concrete registry, one
;;;; canned record, serves the abstract API; the registry behavior suite lives
;;;; with EIKONAL.HARNESS.JOBS.JOBS-LOCAL, exactly as upstream keeps it.  The
;;;; invariant spec is not ported — `@deepseek-ai/dsh-invariants' is recorded as not
;;;; ported, so there is nothing for the companion to register with.
;;;;
;;;; Two native differences from the source spec:
;;;;
;;;;   The registry is mounted, not constructed into a context
;;;;     The source's `make-instance' of a `cordis:defservice' subclass registered
;;;;     it under `jobs' as a side effect.  The native subclass is a plain
;;;;     DEFINE-SERVICE service, so MOUNT-NATIVE-JOBS provides it through the compat
;;;;     adapter under the same key; both implementations then refuse a second
;;;;     mount at the tree's provide step.
;;;;   The bare seam is refused where a row constructs it
;;;;     The source plugged the seam plugin and awaited the failed fiber.  The
;;;;     native seam refuses construction itself, which is the same load failure:
;;;;     the hosted rule below is what a composition row would use, so the adapter
;;;;     constructs it and the mount fails with the abstract-seam condition.

(in-package #:eikonal.harness.native.jobs/tests)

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
  (:documentation "A second implementation, which the one-per-tree-key rule refuses."))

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
  (let* ((ctx (make-context))
         (registry (make-instance 'stub-job-registry)))
    (eikonal.harness.test-support.jobs-testkit:mount-native-jobs ctx registry)
    (is (eq registry (context-get ctx +jobs-service-name+)))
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
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.jobs-testkit:mount-native-jobs
     ctx (make-instance 'stub-job-registry))
    ;; One implementation per tree key.  Each native-context-plugin starts its own
    ;; native context, so the native side could hold two registries; what refuses
    ;; the second is the adapter's provide of +JOBS-SERVICE-NAME+, which is the
    ;; same one-per-context rule the source got from Cordis' own guard.
    (let* ((second-fiber
             (nth-value 1
                        (eikonal.harness.test-support.jobs-testkit:mount-native-jobs
                         ctx (make-instance 'second-job-registry))))
           (condition (signalled-condition (lambda () (fiber-await second-fiber)))))
      (is (typep condition 'duplicate-service-error))
      (is (search "has been registered" (princ-to-string condition))))))

;; The hosted rule a composition row's construction goes through.  It states the
;; seam's own defaults, so the constructor guard is what a row naming the seam
;; hits; the rule belongs to the test because the native seam is never a row.
(eikonal.harness.native.compat:define-hosted-service job-registry (host config)
  :name :job-registry)

(test mounting-the-abstract-seam-directly-fails-loudly-at-load
  (let* ((ctx (make-context))
         (fiber (context-plugin
                 ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list :job-registry)
                       :provide nil))))
    (is (eq :failed (fiber-state fiber)))
    (is (signalled-with "abstract job registry seam; load an implementation such as @deepseek-ai/dsh-jobs-local"
                        (lambda () (fiber-await fiber))))
    ;; A refused load registers nothing.
    (is (null (context-get ctx +jobs-service-name+)))))

;;; ---------------------------------------------------------------------------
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
                                  :snapshots snapshots)))
    (is (equal '("bash-1" "bash-2")
               (mapcar #'job-snapshot-id (running-jobs registry "s1"))))
    ;; The activity items name the job and, when it has one, its label.
    (is (equal '((:id "bash-1" :label "sleep 60") (:id "bash-2"))
               (job-activity-items registry "s1")))))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge
;;; ---------------------------------------------------------------------------
;;; The tree row still mounts the legacy LOCAL-JOB-REGISTRY provider while
;;; consumers switch their imports, so the two directions are exercised here: the
;;; native generics over an object of the legacy seam class, and the legacy
;;; generics over a native registry.

(defclass legacy-stub-job-registry (eikonal.harness.jobs.jobs:job-registry) ()
  (:documentation
   "A concrete registry of the legacy seam class, which the native generics bridge onto.

The legacy base class pins the registered name to +JOBS-SERVICE-NAME+ and
registers the instance on construction, so this fixture is the shape the tree
provides while the row is not swapped."))

(defmethod eikonal.harness.jobs.jobs:job-registry-list
    ((registry legacy-stub-job-registry) &optional caller)
  (declare (ignore registry caller))
  (list (stub-snapshot "bash-1")))

(defmethod eikonal.harness.jobs.jobs:job-registry-start
    ((registry legacy-stub-job-registry) spec)
  (declare (ignore registry))
  (funcall (job-start-run spec))
  (format nil "~a-1" (job-start-kind spec)))

(test native-generics-run-over-the-legacy-provider
  "A native consumer holding the object the tree still provides sees no difference."
  (let* ((ctx (make-context))
         (registry (make-instance 'legacy-stub-job-registry :ctx ctx)))
    (is (eq registry (context-get ctx +jobs-service-name+)))
    (is (equal "bash-1" (job-registry-start registry (stub-spec))))
    (is (equal '("bash-1")
               (mapcar #'job-snapshot-id (job-registry-list registry))))))

;; The native registry is the object the tree would provide once the row is
;; swapped: a mount through the testkit is what a legacy caller would then hold.
(test legacy-generics-run-over-the-native-provider
  "A legacy caller holding a native registry sees the same state."
  (multiple-value-bind (registry fiber)
      (eikonal.harness.test-support.jobs-testkit:mount-native-jobs
       (make-context) (make-instance 'stub-job-registry))
    (declare (ignore fiber))
    (is (equal "bash-1"
               (eikonal.harness.jobs.jobs:job-registry-start registry (stub-spec))))
    (is (equal '("bash-1")
               (mapcar #'job-snapshot-id
                       (eikonal.harness.jobs.jobs:job-registry-list registry))))
    (is (eq :requested
            (eikonal.harness.jobs.jobs:job-registry-kill registry "bash-1")))))
