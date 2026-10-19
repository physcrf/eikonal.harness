;;;; combinators.lisp --- parallel(), pipeline(), and the slot pool

(in-package #:eikonal.harness.workflow.workflow-ptc/tests)

(in-suite workflow-ptc-suite)

(defmacro failing (&body body)
  `(lambda () ,@body))

;;; ---------------------------------------------------------------------------
;;; parallel()
;;;

(test parallel-keeps-each-items-value
  (is (equal '(1 2 3)
             (run-parallel (list (lambda () 1) (lambda () 2) (lambda () 3))))))

(test parallel-maps-an-ordinary-failure-to-a-null
  (is (equal '(1 :null 3)
             (run-parallel (list (lambda () 1)
                                 (lambda () (error "child failed"))
                                 (lambda () 3))))))

(test parallel-propagates-a-fatal-workflow-error
  ;; A tripped cap or a typo'd option must kill the script, not become one item's null.
  (let ((caught nil))
    (handler-case
        (run-parallel (list (lambda () 1)
                            (lambda () (assert-agent-cap 2 2))))
      (workflow-error (condition) (setf caught (workflow-error-code condition))))
    (is (equal "AGENT_CAP" caught))))

;;; ---------------------------------------------------------------------------
;;; pipeline()
;;;

(test each-item-runs-its-stages-in-order
  (let ((trail '()))
    (let ((results (run-pipeline
                    '(1 2)
                    (list (lambda (value item index)
                            (declare (ignore item index))
                            (push (list :first value) trail)
                            (* value 10))
                          (lambda (value item index)
                            (declare (ignore item index))
                            (push (list :second value) trail)
                            (+ value 1))))))
      (is (equal '(11 21) results))
      ;; Item 1 finished both stages before item 2 started: no barrier, but per-item order.
      (is (equal '((:second 20) (:first 2) (:second 10) (:first 1)) trail)))))

(test pipeline-stops-an-items-remaining-stages-after-a-failure
  (let ((second-stage-calls 0))
    (let ((results (run-pipeline
                    '(1 2)
                    (list (lambda (value item index)
                            (declare (ignore index))
                            (if (= item 1) (error "stage failed") value))
                          (lambda (value item index)
                            (declare (ignore item index))
                            (incf second-stage-calls)
                            value)))))
      ;; Item 1 failed in stage 1, so its stage 2 never ran; item 2 completed.
      (is (equal '(:null 2) results))
      (is (= 1 second-stage-calls)))))

(test pipeline-propagates-a-fatal-workflow-error
  (let ((caught nil))
    (handler-case
        (run-pipeline '(1)
                      (list (lambda (value item index)
                              (declare (ignore value item index))
                              (assert-item-cap 5 2 "pipeline()"))))
      (workflow-error (condition) (setf caught (workflow-error-code condition))))
    (is (equal "ITEM_CAP" caught))))

;;; ---------------------------------------------------------------------------
;;; The slot pool
;;;

(test the-first-callers-get-the-slots
  (let ((pool (make-agent-slot-pool 2)))
    (is (eq :acquired (acquire-agent-slot pool)))
    (is (eq :acquired (acquire-agent-slot pool)))
    (is (= 2 (agent-slot-pool-active pool)))
    ;; The third call waits.
    (let ((ticket (acquire-agent-slot pool)))
      (is (consp ticket))
      (is (= 2 (agent-slot-pool-active pool))))))

(test waiters-are-granted-in-fifo-order
  (let* ((pool (make-agent-slot-pool 1))
         (granted '()))
    (acquire-agent-slot pool)
    (let ((first-ticket (acquire-agent-slot pool))
          (second-ticket (acquire-agent-slot pool)))
      (set-waiter-callback first-ticket (lambda () (push :first granted)))
      (set-waiter-callback second-ticket (lambda () (push :second granted)))
      ;; One release grants the oldest waiter and does not free a slot.
      (release-agent-slot pool)
      (is (equal '(:first) granted))
      (is (= 1 (agent-slot-pool-active pool)))
      ;; The next release grants the second; its slot then frees.
      (release-agent-slot pool)
      (is (equal '(:second :first) granted))
      (is (= 1 (agent-slot-pool-active pool)))
      (release-agent-slot pool)
      (is (zerop (agent-slot-pool-active pool))))))
