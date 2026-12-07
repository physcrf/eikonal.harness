;;;; recovery-policy.lisp --- the turn-level recovery policies.
;;;;
;;;; The restarts themselves are covered in TOOLS.LISP; these cases pin the
;;;; decision layer and the HANDLER-BIND wrapper that RUN-TURN installs.

(in-package #:eikonal.harness.native.tools/tests)

(defun failed-call (code attempt)
  "A TOOL-CALL-FAILED whose cause carries machine-readable CODE."
  (make-condition
   'tool-call-failed
   :cause (make-condition 'eikonal.harness.native.llm:harness.error
                          :code code :message "probe")
   :exec nil
   :attempt attempt))

(test policies-decide-from-the-cause-and-attempt
  (let ((retry (make-instance 'retry-transient-policy :max-attempts 2))
        (fail-fast (make-instance 'fail-fast-policy))
        (interactive (make-instance 'interactive-policy)))
    (is (eq :retry (decide-tool-recovery retry (failed-call "TIMEOUT" 0))))
    (is (eq :retry (decide-tool-recovery retry (failed-call "TRANSPORT" 1))))
    ;; Not transient, or the budget is already spent: decline.
    (is (null (decide-tool-recovery retry (failed-call "INVALID_ARGS" 0))))
    (is (null (decide-tool-recovery retry (failed-call "TIMEOUT" 2))))
    ;; Fail-fast is the pre-policy behaviour.
    (is (null (decide-tool-recovery fail-fast (failed-call "TIMEOUT" 0))))
    (is (null (decide-approval-recovery fail-fast
                                        (make-condition 'tool-approval-refused
                                                        :outcome :unavailable
                                                        :tool-name "x"
                                                        :attempt 0))))
    ;; Interactive hands the condition to the debugger.
    (is (eq :debugger (decide-tool-recovery interactive (failed-call "TIMEOUT" 3))))))

(test transient-tool-failure-p-recognizes-codes
  (is (transient-tool-failure-p
       (make-condition 'eikonal.harness.native.llm:harness.error
                       :code "TIMEOUT" :message "x")))
  (is (not (transient-tool-failure-p
            (make-condition 'eikonal.harness.native.llm:harness.error
                            :code "INVALID_ARGS" :message "x"))))
  (is (not (transient-tool-failure-p nil))))

(test with-turn-recovery-invokes-the-retry-restart
  ;; The wrapper must install a HANDLER-BIND so the tool body's restart stays
  ;; reachable.  Here the restart is established by this test instead of the
  ;; pipeline; invoking it is the observable effect.
  (let ((retry (make-instance 'retry-transient-policy))
        (retried nil))
    (with-turn-recovery (retry)
      (restart-case
          (signal 'tool-call-failed :cause (make-condition 'eikonal.harness.native.llm:harness.error
                                                           :code "TIMEOUT" :message "x")
                                    :exec nil :attempt 0)
        (eikonal.harness.native.tools::retry-tool-call ()
          (setf retried t))))
    (is (not (null retried)))))

(test fail-fast-leaves-the-signal-unhandled
  (let ((policy (make-instance 'fail-fast-policy))
        (retried nil))
    (with-turn-recovery (policy)
      (restart-case
          (signal 'tool-call-failed :cause (make-condition 'eikonal.harness.native.llm:harness.error
                                                           :code "TIMEOUT" :message "x")
                                    :exec nil :attempt 0)
        (eikonal.harness.native.tools::retry-tool-call ()
          (setf retried t))))
    (is (not retried))))

;;; ---------------------------------------------------------------------------
;;; Approval: a policy re-asks after the channel reports :unavailable
;;; ---------------------------------------------------------------------------

(defclass retry-unavailable-approval-policy (recovery-policy)
  ()
  (:documentation "Answer :RETRY when the channel is :UNAVAILABLE (RH2.1)."))

(defmethod decide-approval-recovery ((policy retry-unavailable-approval-policy) condition)
  (when (eq (tool-approval-refused-outcome condition) :unavailable)
    :retry))

(test approval-unavailable-is-re-asked-by-the-policy
  ;; RH2.1 验收②：审批通道第一次报 :unavailable；策略答 :retry 后重新问一次，
  ;; 这次用户允许，工具正常执行。转发给用户的动作由宿主完成，这里验证的是
  ;; 策略 → RETRY-APPROVAL → 工具继续这条链。
  (let ((asks 0)
        (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asks)
                       (if (= asks 1) :unavailable :allowed-once))))
        (policy (make-instance 'retry-unavailable-approval-policy)))
    (let ((result (with-tool-recovery (policy) (call ctx "asked"))))
      (is (not (getf result :is-error)))
      (is (equal "ran:asked" (text-of result)))
      (is (= 2 asks)))))

(test approval-denial-is-not-re-asked-by-the-default-policy
  ;; 默认策略不接管审批拒绝：用户说不行就一次结束，不重复打扰。
  (let ((asks 0)
        (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asks)
                       :rejected)))
        (policy (make-instance 'fail-fast-policy)))
    (let ((result (with-tool-recovery (policy) (call ctx "asked"))))
      (is (getf result :is-error))
      (is (= 1 asks)))))

(defclass deny-approval-policy (recovery-policy)
  ()
  (:documentation "Deny a refused approval without asking again."))

(defmethod decide-approval-recovery ((policy deny-approval-policy) condition)
  (declare (ignore condition))
  :deny)

(defclass continue-approval-policy (recovery-policy)
  ()
  (:documentation "Accept the call without asking again."))

(defmethod decide-approval-recovery ((policy continue-approval-policy) condition)
  (declare (ignore condition))
  (values :continue :allowed-once))

(test approval-policy-can-deny-without-asking-again
  (let ((asks 0)
        (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asks)
                       :unavailable)))
        (policy (make-instance 'deny-approval-policy)))
    (let ((result (with-tool-recovery (policy) (call ctx "asked"))))
      (is (getf result :is-error))
      ;; DENY-APPROVAL takes no arguments; the scenario test guards the same
      ;; restart through the turn, this one pins the direct path.
      (is (= 1 asks)))))

(test approval-policy-can-accept-without-asking-again
  (let ((asks 0)
        (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asks)
                       :unavailable)))
        (policy (make-instance 'continue-approval-policy)))
    (let ((result (with-tool-recovery (policy) (call ctx "asked"))))
      (is (not (getf result :is-error)))
      (is (= 1 asks)))))
