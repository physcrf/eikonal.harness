;;;; suite.lisp --- the workflow runtime's decisions

(in-package #:eikonal.harness.native.workflow-ptc/tests)

(def-suite workflow-ptc-suite :description "The workflow script runtime's decisions.")

(in-suite workflow-ptc-suite)

(defun code-of (thunk)
  "The workflow failure code THUNK signalled, or NIL."
  (eikonal.harness.util.test-support:code-of thunk #'workflow-error-code))

(defun message-of (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (workflow-error (condition) (setf caught (workflow-error-message condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; The error taxonomy
;;;

(test every-code-is-known-and-every-workflow-error-is-fatal
  (dolist (code '("SCRIPT_PARSE" "META_INVALID" "INVALID_ARGUMENT" "UNSUPPORTED_OPTION"
                  "UNSUPPORTED_SCHEMA" "AGENT_CAP" "ITEM_CAP" "AGENT_START"
                  "AGENT_RESULT" "RESULT_UNSERIALIZABLE" "CANCELLED"))
    (is (member code +workflow-error-codes+ :test #'equal)))
  ;; A workflow error is fatal, so a combinator must propagate it.
  (let ((caught (handler-case (progn (assert-agent-cap 1 1) nil)
                  (workflow-error (condition) condition))))
    (is (fatal-workflow-error-p caught)))
  ;; An ordinary error is not a workflow error at all, so it becomes a per-item null.
  (is (not (fatal-workflow-error-p (make-condition 'simple-error)))))

;;; ---------------------------------------------------------------------------
;;; agent() options
;;;

(test a-supported-options-bag-is-normalized
  (let ((options (read-agent-options (list "label" "read files"
                                           "phase" "explore"
                                           "provider" "p"
                                           "model" "m"
                                           "schema" (list "type" "object")))))
    (is (equal "read files" (getf options :label)))
    (is (equal "explore" (getf options :phase)))
    (is (equal "p" (getf options :provider)))
    (is (equal "m" (getf options :model)))
    (is (equal "object" (eikonal.harness.util.json:json-object-field (getf options :schema) "type"))))
  ;; An empty bag is fine; an absent bag too.
  (is (null (read-agent-options '())))
  (is (null (read-agent-options nil))))

(test a-deferred-or-unknown-option-is-refused-with-its_name
  (let ((message (message-of (lambda () (read-agent-options (list "effort" "high"))))))
    (is (search "option \"effort\" is deferred" message))
    (is (search "supported: label, phase, schema, provider, model" message)))
  (let ((message (message-of (lambda () (read-agent-options (list "maxTokens" 10))))))
    (is (search "option \"maxTokens\" is not recognized" message)))
  ;; A member that must be a string is refused when it is not.
  (is (equal "INVALID_ARGUMENT"
             (code-of (lambda () (read-agent-options (list "label" 42)))))))

;;; ---------------------------------------------------------------------------
;;; Labels and child output
;;;

(test the-default-label-is-the-first-line-bounded
  (is (equal "run the tests" (default-label "run the tests")))
  ;; Only the first line is used.
  (is (equal "first line" (default-label (format nil "first line~%second line"))))
  ;; A long line is cut at 47 characters with an ellipsis, so the label is 48 total.
  (let* ((prompt (make-string 60 :initial-element #\a))
         (label (default-label prompt)))
    (is (= 48 (length label)))
    (is (string= "…" (subseq label 47)))))

(test child-output-is-the-joined-text-blocks
  (let ((blocks (vector (list "type" "text" "text" "one ")
                        (list "type" "tool-call" "name" "read")
                        (list "type" "text" "text" "two"))))
    ;; Tool calls and other blocks are not part of the answer, and text joins without spaces.
    (is (equal "one two" (output-text blocks))))
  (is (equal "" (output-text (vector)))))

;;; ---------------------------------------------------------------------------
;;; Caps
;;;

(test the-agent-cap-refuses-at-the-limit
  (is (null (assert-agent-cap 0 2)))
  (is (null (assert-agent-cap 1 2)))
  (let ((message (message-of (lambda () (assert-agent-cap 2 2)))))
    (is (search "reached its total agent cap (2)" message))
    ;; The message says what a legitimate scale should change.
    (is (search "maxTotalAgents" message))))

(test the-item-cap-refuses-over-the-limit
  (is (null (assert-item-cap 2 2 "parallel()")))
  (let ((message (message-of (lambda () (assert-item-cap 3 2 "pipeline()")))))
    (is (search "pipeline() received 3 items" message))
    (is (search "maxItemsPerCall" message))))

;;; ---------------------------------------------------------------------------
;;; phase() and log()
;;;

(test phase-and-log-validate-their-arguments
  (is (equal "explore" (check-phase "explore")))
  (is (equal "hello" (check-log "hello")))
  (is (equal "INVALID_ARGUMENT" (code-of (lambda () (check-phase "")))))
  (is (equal "INVALID_ARGUMENT" (code-of (lambda () (check-phase 42)))))
  (is (equal "INVALID_ARGUMENT" (code-of (lambda () (check-log nil))))))

;;; ---------------------------------------------------------------------------
;;; Closed step kinds (P8.2)
;;;

(test the-plan-step-kinds-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-step
          (kind) eikonal.harness.native.workflow::+plan-step-kind-keywords+
        (:phase nil)))))

(eikonal.harness.util.test-support:define-test-runner run-tests workflow-ptc-suite "Harness workflow runtime Common Lisp port")
