;;;; engine.lisp --- the mountable engine and its plan
;;;;
;;;; The source suite loaded the Cordis plugin `workflow-ptc' and read the engine
;;;; back with `context-get'.  The native engine is a plain service: this fixture
;;;; constructs it with its row configuration and an emitter capability that
;;;; records the `workflow/*' events the source observed through a context
;;;; listener, activates it (the lifecycle step a native context performs), and
;;;; then swaps its child runner.  No context is needed, so the tests run the
;;;; engine directly.

(in-package #:eikonal.harness.native.workflow-ptc/tests)

(in-suite workflow-ptc-suite)

(defun mount-engine (&key (runner nil) (config nil))
  "An activated engine whose child runner is RUNNER and whose events are recorded.

CONFIG is the row configuration passed to the service constructor.  Answers
`(VALUES NIL ENGINE EVENTS)' where EVENTS returns `(EVENT . ARGUMENTS)' newest
last; CTX is NIL because a native engine needs no context."
  (let* ((events '())
         (engine (make-workflow-ptc
                  :configuration (make-workflow-ptc-config config)
                  :emitter (lambda (name &rest arguments)
                             (push (cons name arguments) events)))))
    (eikonal.harness.native.service:activate engine)
    (when runner
      (setf (engine-runner engine) runner))
    (values nil engine (lambda () (nreverse events)))))

(defun plan-json (steps)
  (list "steps" (coerce steps 'vector)))

(defun agent-step (prompt &optional (label nil) (schema nil))
  (list "agent" (append (list "prompt" prompt)
                        (when label (list "label" label))
                        (when schema (list "schema" schema)))))

(defun start-plan (engine plan &key (meta '("name" "demo" "description" "a demo")) (signal nil))
  (eikonal.harness.native.workflow:workflow-engine-start
   engine (list :meta meta :plan plan :parent nil :signal signal)))

(test a-plan-runs-agents-in-order-and-answers-their-values
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request)
                              (declare (ignore ctx))
                              (values (format nil "ran ~a" (getf request :prompt)) nil)))
    (declare (ignore events))
    (let* ((plan (plan-json (list (agent-step "one") (agent-step "two"))))
           (run (start-plan engine plan)))
      (is (eq :completed (eikonal.harness.native.workflow:workflow-run-status run)))
      (is (equalp #("ran one" "ran two")
                  (eikonal.harness.native.workflow:workflow-run-value run)))
      (is (= 2 (eikonal.harness.native.workflow:workflow-run-agents-started run))))))

(test a-failed-child-becomes-a-null-item
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request)
                              (declare (ignore ctx))
                              (if (equal "bad" (getf request :prompt))
                                  (values nil "child failed")
                                  (values "ok" nil))))
    (declare (ignore events))
    (let ((run (start-plan engine (plan-json (list (agent-step "bad") (agent-step "good"))))))
      (is (eq :completed (eikonal.harness.native.workflow:workflow-run-status run)))
      (is (equalp #(:null "ok") (eikonal.harness.native.workflow:workflow-run-value run))))))

(test a-parallel-step-answers-one-entry-per-call
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request)
                              (declare (ignore ctx))
                              (values (format nil "p:~a" (getf request :prompt)) nil)))
    (declare (ignore events))
    (let* ((plan (plan-json (list (list "parallel"
                                        (vector (list "prompt" "a") (list "prompt" "b"))))))
           (run (start-plan engine plan)))
      (is (equalp #(#("p:a" "p:b")) (eikonal.harness.native.workflow:workflow-run-value run))))))

(test a-pipeline-feeds-each-stage-the-item
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request)
                              (declare (ignore ctx))
                              (values (getf request :prompt) nil)))
    (declare (ignore events))
    (let* ((plan (plan-json
                  (list (list "pipeline"
                              (list "items" (vector "x" 7)
                                    "stages" (vector (list "prompt" "stage1")))))))
           (run (start-plan engine plan)))
      (is (eq :completed (eikonal.harness.native.workflow:workflow-run-status run)))
      ;; The run value is one entry per step; this step is one entry per item, and
      ;; each item one entry per stage, whose prompt carried the item as JSON.
      (let* ((value (eikonal.harness.native.workflow:workflow-run-value run))
             (items (aref value 0)))
        (is (= 1 (length value)))
        (is (= 2 (length items)))
        (is (= 1 (length (aref items 0))))
        (is (search "\"x\"" (aref (aref items 0) 0)))
        (is (search "7" (aref (aref items 1) 0)))))))

(test phase-and-log-emit-their-events
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request) (declare (ignore ctx request)) (values "ok" nil)))
    (start-plan engine (plan-json (list (list "phase" "research")
                                        (list "log" "working")
                                        (agent-step "go"))))
    (let ((names (mapcar #'car (funcall events))))
      (is (equal '("workflow/start" "workflow/phase" "workflow/log" "workflow/end") names)))))

(test an-invalid-plan-is-refused-before-the-run-publishes
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request) (declare (ignore ctx request)) (values "ok" nil)))
    (handler-case
        (progn (start-plan engine (plan-json (list (list "agent" (list "label" "no prompt")))))
               (fail "expected the plan to be refused"))
      (eikonal.harness.native.workflow:workflow-error (condition)
        (is (equal "INVALID_ARGUMENT"
                   (eikonal.harness.native.workflow:workflow-error-code condition)))))
    ;; Nothing was published: the body never ran.
    (is (null (funcall events)))))

(test the-agent-cap-stops-a-runaway-plan
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request) (declare (ignore ctx request)) (values "ok" nil)))
    (let ((run (start-plan engine (plan-json (list (agent-step "a") (agent-step "b") (agent-step "c"))))))
      (declare (ignore events))
      (is (eq :completed (eikonal.harness.native.workflow:workflow-run-status run))))
    ;; With a cap of two the third call is refused and the run fails as an error.
    (multiple-value-bind (ctx2 engine2 events2)
        (mount-engine :config (list :max-total-agents 2)
                      :runner (lambda (request)
                                (declare (ignore request))
                                (values "ok" nil)))
      (declare (ignore ctx2 events2))
      (let ((run (start-plan engine2 (plan-json (list (agent-step "a") (agent-step "b") (agent-step "c"))))))
        (is (eq :error (eikonal.harness.native.workflow:workflow-run-status run)))
        (is (search "agent cap" (eikonal.harness.native.workflow:workflow-run-error run)))))))

(test a-cancelled-run-settles-as-cancelled
  (multiple-value-bind (ctx engine events)
      (mount-engine :runner (lambda (request) (declare (ignore ctx request)) (values "ok" nil)))
    (declare (ignore events))
    (let ((signal (eikonal.harness.util.timeout:make-abort-signal)))
      (eikonal.harness.util.timeout:abort-signal-abort signal "cancelled")
      (let ((run (start-plan engine (plan-json (list (agent-step "a"))) :signal signal)))
        (is (eq :cancelled (eikonal.harness.native.workflow:workflow-run-status run)))))))
