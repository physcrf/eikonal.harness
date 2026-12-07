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
