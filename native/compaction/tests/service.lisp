;;;; service.lisp --- the seam's contract
;;;;
;;;; Port of `compaction/tests/compaction.spec.ts'.  A trivial concrete engine
;;;; implements the abstract contract; the Service Definition package owns no
;;;; algorithm, so these cases exercise registration, the abstract method shape,
;;;; event threading, and the `compaction/*' event vocabulary.  The invariant spec
;;;; is not ported — `@deepseek-ai/dsh-invariants' is recorded as not ported, so
;;;; there is nothing for the companion to register with.
;;;;
;;;; Two native differences from the source spec:
;;;;
;;;;   The engine is mounted, not constructed into a context
;;;;     The source's `make-instance' of a `cordis:defservice' subclass registered
;;;;     it under `compaction' as a side effect.  The native subclass is a plain
;;;;     DEFINE-SERVICE service, so MOUNT-NATIVE-COMPACTION provides it through the
;;;;     compat adapter under the same key; both implementations then refuse a
;;;;     second mount at the tree's provide step.
;;;;   The bare seam is refused where a row constructs it
;;;;     The source plugged the seam plugin and awaited the failed fiber.  The
;;;;     native seam refuses construction itself, which is the same load failure:
;;;;     the hosted rule below is what a composition row would use, so the adapter
;;;;     constructs it and the mount fails with the abstract-seam condition.
;;;;
;;;; The refusal family and the service key are this package's own, so the cases
;;;; need no second spelling of either.

(in-package #:eikonal.harness.native.compaction/tests)

(in-suite compaction-suite)

;;; ---------------------------------------------------------------------------
;;; The stub engine
;;; ---------------------------------------------------------------------------

(defclass stub-compaction-engine (compaction-engine)
  ((last-signal :initarg :last-signal :initform nil :accessor stub-last-signal))
  (:documentation
   "A concrete engine implementing the abstract contract over one log-only
compaction.  It records the signal handed to the most recent call, to prove it
threads through."))

(defmethod compaction-engine-compact-if-needed ((engine stub-compaction-engine)
                                               agent trigger signal)
  (declare (ignore agent trigger))
  (setf (stub-last-signal engine) signal)
  nil)

(defmethod compaction-engine-compact-now ((engine stub-compaction-engine)
                                          agent signal &optional source-command-id)
  (declare (ignore agent source-command-id))
  (setf (stub-last-signal engine) signal)
  nil)

(defmethod compaction-engine-compact-region ((engine stub-compaction-engine)
                                             start end agent &optional signal)
  "Append the minimal lock plus log-only events, then the correlated replacement.

This is the stub's part of the contract: `compaction/start', `compaction/summary',
the replacement `user/message' whose source is a checkpoint, and
`compaction/end'."
  (setf (stub-last-signal engine) signal)
  (let* ((session (getf agent :session))
         (summary (vector (text-block "stub")))
         (surface (surface-manager-nodes (session-surface session)))
         (start-index (position start surface))
         (end-index (position end surface)))
    (when (or (null start-index) (null end-index) (< end-index start-index))
      (error "stub compact range is invalid"))
    (let* ((shadowed-seqs (subseq surface start-index (1+ end-index)))
           (compaction-id (compaction-id "stub-compaction"))
           (start-event (session-append session :compaction/start
                                        (list :compaction-id compaction-id :turn 0)))
           (summary-event (session-append session :compaction/summary
                                          (list :compaction-id compaction-id
                                                :summary summary
                                                :shadowed-range (list :start start :end end)
                                                :shadowed-seqs shadowed-seqs
                                                :shadowed-token-count 0
                                                :provider "mock"
                                                :model "stub"))))
      (session-append session :user/message
                      (create-user-message summary (compact-checkpoint-source compaction-id))
                      :surface-op (make-replace-surface-op start end)
                      :source-event-seqs (concatenate 'vector
                                                      (vector (event-seq start-event)
                                                              (event-seq summary-event))
                                                      shadowed-seqs))
      (let ((end-event (session-append session :compaction/end
                                       (list :compaction-id compaction-id :turn 0))))
        (list :compaction-id compaction-id
              :start-seq (event-seq start-event)
              :summary-seq (event-seq summary-event)
              :end-seq (event-seq end-event)
              :summary summary
              :shadowed-range (list :start start :end end)
              :shadowed-seqs shadowed-seqs
              :shadowed-token-count 0)))))

(defun stub-agent (session &optional model)
  "The minimum context the seam needs: a session and routing options."
  (list :session session :options (if model (list :model model) '())))

(defun manual-agent (session)
  "A manual context, whose maintenance hook runs its task under a fresh signal."
  (append (stub-agent session)
          (list :run-maintenance (lambda (task) (funcall task :maintenance-signal)))))

(defun original-user (session)
  "Append one original user message, answering its event."
  (session-append session :user/message
                  (create-user-message (vector (text-block "original")) (list :kind :user))
                  :surface-op :append))

(defun mount-engine (ctx engine)
  "Mount ENGINE through the compaction testkit, answering (VALUES ENGINE FIBER)."
  (eikonal.harness.test-support.compaction-testkit:mount-native-compaction ctx engine))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test a-concrete-subclass-registers-as-the-compaction-service
  (let* ((ctx (cordis:make-context))
         (engine (make-instance 'stub-compaction-engine)))
    (mount-engine ctx engine)
    (is (eq engine (cordis:context-get ctx +compaction-service-name+)))
    (is (typep (cordis:context-get ctx +compaction-service-name+) 'stub-compaction-engine))))

(test disposing-the-fiber-unregisters-the-compaction-service
  (let* ((ctx (cordis:make-context))
         (engine (make-instance 'stub-compaction-engine)))
    (multiple-value-bind (mounted fiber) (mount-engine ctx engine)
      (declare (ignore mounted))
      (is (typep (cordis:context-get ctx +compaction-service-name+)
                 'stub-compaction-engine))
      (cordis:fiber-dispose fiber)
      (is (null (cordis:context-get ctx +compaction-service-name+))))))

(test exposes-the-abstract-contract-methods
  (let* ((engine (make-instance 'stub-compaction-engine))
         (session (session-create "s"))
         (signal :first-signal))
    (is (null (compaction-engine-compact-if-needed engine (stub-agent session)
                                                   :pressure signal)))
    (let ((second :second-signal))
      (is (null (compaction-engine-compact-now engine (manual-agent session) second)))
      (is (eq second (stub-last-signal engine))))))

(test compaction-events-are-log-only-and-the-replacement-carries-a-checkpoint
  (let* ((engine (make-instance 'stub-compaction-engine))
         (session (session-create "s"))
         (original (original-user session))
         (result (compaction-engine-compact-region engine
                                                   (event-seq original)
                                                   (event-seq original)
                                                   (stub-agent session "m"))))
    (let ((start-event (first (events-of-type session :compaction/start))))
      (is (not (null start-event)))
      ;; Log-only: the event is not a surface event, so no surface metadata was
      ;; written.
      (is (null (getf start-event :surface-op))))
    (is (deep-equal-json (vector (text-block "stub")) (compaction-result-summary result)))
    (is (> (compaction-result-summary-seq result) (compaction-result-start-seq result)))
    (is (> (compaction-result-end-seq result) (compaction-result-summary-seq result)))
    (is (equal (list :start (event-seq original) :end (event-seq original))
               (compaction-result-shadowed-range result)))
    (is (equalp (vector (event-seq original)) (compaction-result-shadowed-seqs result)))
    (let ((checkpoint (find-if (lambda (event)
                                 (and (eq (event-type event) :user/message)
                                      (is-compact-checkpoint-source
                                       (getf (event-data event) :source))))
                               (session-events session 0 nil :decode nil))))
      (is (not (null checkpoint)))
      (is (equal (compact-checkpoint-source (compaction-result-compaction-id result))
                 (getf (event-data checkpoint) :source))))
    (is (null (is-compact-checkpoint-source (list :kind :plugin :plugin "other"))))
    (is (null (is-compact-checkpoint-source (list :kind :user))))
    (is (equal '(:compaction/start :compaction/summary :compaction/end)
               (loop for event across (session-events session 0 nil :decode nil)
                     when (eql 0 (search "compaction/"
                                          (string-downcase (string (event-type event)))))
                       collect (event-type event))))))

(test threads-the-cancellation-signal-through-to-the-backend
  (let* ((engine (make-instance 'stub-compaction-engine))
         (session (session-create "s"))
         (signal :controller-signal)
         (original (original-user session)))
    (compaction-engine-compact-region engine
                                      (event-seq original)
                                      (event-seq original)
                                      (stub-agent session "m")
                                      signal)
    (is (eq signal (stub-last-signal engine)))
    (compaction-engine-compact-if-needed engine (stub-agent session)
                                         :context-overflow signal)
    (is (eq signal (stub-last-signal engine)))))

;;; ---------------------------------------------------------------------------
;;; The one-implementation rule
;;; ---------------------------------------------------------------------------

(defclass second-compaction-engine (stub-compaction-engine) ()
  (:documentation "A second provider, which the one-service rule must refuse."))

(test loading-a-second-implementation-refuses-one-compaction-service-per-context
  (let ((ctx (cordis:make-context)))
    (mount-engine ctx (make-instance 'stub-compaction-engine))
    ;; One implementation per tree key.  Each native-context-plugin starts its own
    ;; native context, so the native side could hold two engines; what refuses the
    ;; second is the adapter's provide of +COMPACTION-SERVICE-NAME+, which is the
    ;; same one-implementation-per-context rule the source got from Cordis' guard.
    (let ((second-fiber
            (nth-value 1 (mount-engine ctx (make-instance 'second-compaction-engine)))))
      (is (typep (cordis:fiber-error second-fiber) 'cordis:duplicate-service-error))
      (is (search "has been registered"
                  (princ-to-string (cordis:fiber-error second-fiber)))))))

;; The hosted rule a composition row's construction goes through.  It states the
;; seam's own defaults, so the constructor guard is what a row naming the seam
;; hits; the rule belongs to the test because the native seam is never a row.
(eikonal.harness.native.compat:define-hosted-service compaction-engine (host config)
  :name :compaction-engine)

(test mounting-the-abstract-seam-directly-fails-loudly-at-load
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin
                 ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list :compaction-engine)
                       :provide nil))))
    (is (eq :failed (cordis:fiber-state fiber)))
    (is (signalled-with
         "abstract compaction engine seam; load an implementation such as @deepseek-ai/dsh-compaction-basic"
         (lambda () (cordis:fiber-await fiber))))
    ;; A refused load registers nothing.
    (is (null (cordis:context-get ctx +compaction-service-name+)))))
