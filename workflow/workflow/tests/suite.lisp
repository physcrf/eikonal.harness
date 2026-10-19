;;;; suite.lisp --- events and the run lifecycle

(in-package #:eikonal.harness.workflow.workflow/tests)

(def-suite workflow-engine-suite :description "The workflow engine's event and run lifecycle.")

(in-suite workflow-engine-suite)

;;; ---------------------------------------------------------------------------
;;; Events
;;;

(test an-event-reaches-every-listener-in-registration-order
  (let* ((engine (make-workflow-engine))
         (seen '()))
    (workflow-on engine "workflow/log" (lambda (message) (push (list :first message) seen)))
    (workflow-on engine "workflow/log" (lambda (message) (push (list :second message) seen)))
    (workflow-emit engine "workflow/log" "hello")
    (is (equal '((:second "hello") (:first "hello")) seen))))

(test an-unknown-event-name-is-refused
  (let ((engine (make-workflow-engine)))
    (let ((caught nil))
      (handler-case (workflow-on engine "workflow/nope" (lambda () nil))
        (error () (setf caught t)))
      (is (not (null caught))))))

(test a-listener-failure-is-contained-and-recorded
  (let* ((engine (make-workflow-engine))
         (seen '()))
    (workflow-on engine "workflow/phase" (lambda (title) (declare (ignore title)) (error "sink down")))
    (workflow-on engine "workflow/phase" (lambda (title) (push title seen)))
    ;; The emitting caller continues, and the second listener still runs.
    (workflow-emit engine "workflow/phase" "explore")
    (is (equal '("explore") seen))
    (let ((failure (first (eikonal.harness.workflow.workflow::workflow-engine-contained-failures engine))))
      (is (equal "workflow/phase" (car failure)))
      (is (string= "sink down" (princ-to-string (cdr failure)))))))

(test a-listener-disposer-removes-it
  (let* ((engine (make-workflow-engine))
         (calls 0)
         (dispose (workflow-on engine "workflow/log"
                               (lambda (message) (declare (ignore message)) (incf calls)))))
    (workflow-emit engine "workflow/log" "one")
    (funcall dispose)
    (workflow-emit engine "workflow/log" "two")
    (is (= 1 calls))))

;;; ---------------------------------------------------------------------------
;;; Settling a run
;;;

(test a-run-settles-once-and-emits-end-once
  (let* ((engine (make-workflow-engine))
         (run (make-workflow-run :id "r1"))
         (ends 0))
    (workflow-on engine "workflow/end" (lambda (settled) (declare (ignore settled)) (incf ends)))
    (is (workflow-settle engine run :status :completed :value 42))
    (is (eq :completed (workflow-run-status run)))
    (is (= 42 (workflow-run-value run)))
    ;; A second settle changes nothing and emits nothing.
    (is (null (workflow-settle engine run :status :failed :error "late")))
    (is (eq :completed (workflow-run-status run)))
    (is (= 1 ends))))

(test a-failed-run-carries-its-text-instead-of-signalling
  ;; A script failure is data: the run's result never rejects, it settles with a status.
  (let* ((engine (make-workflow-engine))
         (run (make-workflow-run :id "r2")))
    (workflow-settle engine run :status :failed :error "script threw")
    (is (eq :failed (workflow-run-status run)))
    (is (equal "script threw" (workflow-run-error run)))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;;

(test a-disposed-engine-stays-silent
  (let* ((engine (make-workflow-engine))
         (run (make-workflow-run :id "r3"))
         (events 0))
    (workflow-on engine "workflow/log" (lambda (message) (declare (ignore message)) (incf events)))
    (workflow-engine-dispose engine)
    (is (workflow-engine-disposed-p engine))
    ;; Neither a log nor a settle emits after disposal.
    (workflow-emit engine "workflow/log" "quiet")
    (workflow-settle engine run :status :cancelled)
    (is (zerop events))
    ;; The run still records its outcome, so a caller can report it.
    (is (eq :cancelled (workflow-run-status run)))))

(eikonal.harness.util.test-support:define-test-runner run-tests workflow-engine-suite "Harness workflow engine Common Lisp port")
