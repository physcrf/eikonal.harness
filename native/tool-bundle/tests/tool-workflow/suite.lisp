;;;; suite.lisp --- the workflow tool's outcomes

(in-package #:eikonal.harness.native.tool-workflow/tests)

(def-suite tool-workflow-suite :description "The workflow tool's result text and status.")

(in-suite tool-workflow-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (let ((message (princ-to-string condition)))
        (and (search fragment message) message)))))

;;; ---------------------------------------------------------------------------
;;; The result text
;;;

(test the-result-names-the-workflow-and-its-agent-count
  (let ((text (render-workflow-result "review" 1 (list "ok") 1000 t)))
    (is (search "workflow \"review\" completed (1 agent)." text))
    (is (search "Return value:" text))
    (is (search "\"ok\"" text)))
  ;; Plural for anything but one.
  (is (search "(0 agents)" (render-workflow-result "x" 0 nil 1000 nil)))
  (is (search "(2 agents)" (render-workflow-result "x" 2 nil 1000 nil))))

(test an-oversized-value-keeps-a-prefix-and-states-the-remainder
  (let* ((value (make-string 50 :initial-element #\a))
         (text (render-workflow-result "big" 1 value 10 t)))
    ;; The header still appears; the value is cut to the budget.
    (is (search "workflow \"big\"" text))
    (is (search "[truncated: 42 more characters]" text))
    ;; A value inside the budget is not truncated.
    (is (not (search "truncated" (render-workflow-result "small" 1 "abc" 1000 t))))))

(test a-valueless-script-does-not-pretend-to-have-returned-null
  ;; VALUE-P is false, so the text says `null' only as JSON's spelling of "no value".
  (is (search "null" (render-workflow-result "x" 0 nil 100 nil))))

;;; ---------------------------------------------------------------------------
;;; Stop reasons
;;;

(test a-completed-run-has-no-failure-text
  (is (null (stop-reason-error :completed nil))))

(test a-cancelled-run-says-so-and-quotes-its-reason
  (is (equal "workflow run was cancelled" (stop-reason-error :cancelled nil)))
  (is (equal "workflow run was cancelled (owner left)" (stop-reason-error :cancelled "owner left"))))

(test a-failed-run-carries-the-scripts-error
  (is (equal "workflow run failed: boom" (stop-reason-error :error "boom")))
  (is (equal "workflow run failed: unknown error" (stop-reason-error :error nil))))

(test an-unknown-stop-reason-is-reported-abnormally
  (is (search "ended abnormally" (stop-reason-error :mystery nil))))

;;; ---------------------------------------------------------------------------
;;; The job outcome
;;;

(test a-completed-run-carries-the-rendered-value
  (let ((outcome (job-outcome-of :completed 2
                                 (list :name "review" :value (list "a" "b"))
                                 nil 100 t)))
    (is (eq :completed (getf outcome :status)))
    (is (equal "2 agents" (getf outcome :detail)))
    (is (search "workflow \"review\" completed" (getf outcome :result)))))

(test a-cancelled-run-leaves-its-detail-to-the-registry
  ;; Only the status: the kill reason the registry forwarded is the one that wins.
  (is (equal '(:status :killed) (job-outcome-of :cancelled 1 nil "stop" 100 t))))

(test an-errored-run-fails-with-the-scripts-error
  (let ((outcome (job-outcome-of :error 1 nil "boom" 100 t)))
    (is (eq :failed (getf outcome :status)))
    (is (equal "boom" (getf outcome :detail))))
  (is (equal "unknown error" (getf (job-outcome-of :error 0 nil nil 100 t) :detail))))

;;; ---------------------------------------------------------------------------
;;; Closed run statuses (P8.2)
;;;

(test the-workflow-run-statuses-are-closed
  (let ((set (find-symbol "+WORKFLOW-RUN-STATUSES+" "EIKONAL.HARNESS.NATIVE.TOOL-WORKFLOW")))
    (is (not (null set)))
    (fiveam:signals error
      (macroexpand-1
       `(eikonal.harness.util.closed-set:define-closed-dispatch %probe-status
            (status run config) ,set
          (:completed nil))))))

(eikonal.harness.util.test-support:define-test-runner run-tests tool-workflow-suite "Harness workflow tool Common Lisp port")
