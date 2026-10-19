;;;; timed.lisp --- the foreground timed wait

(in-package #:eikonal.harness.interaction.user-questions/tests)

(in-suite user-questions-suite)

(defun code-of (condition)
  (user-question-error-code condition))

(test a-timed-wait-needs-a-positive-platform-timer
  (is (= 1 (validate-timed-wait 1)))
  (is (= 2147483647 (validate-timed-wait 2147483647)))
  (dolist (timeout '(0 -1 2147483648 1.5 nil))
    (let ((caught nil))
      (handler-case (validate-timed-wait timeout)
        (user-question-error (condition) (setf caught (code-of condition))))
      (is (equal "BAD_TIMEOUT" caught)))))

(test a-wait-counts-down-to-its-deadline
  (let ((wait (make-timed-question-wait "call-1" 1000 5000)))
    (is (= 1000 (timed-wait-remaining wait 5000)))
    (is (= 250 (timed-wait-remaining wait 5750)))
    ;; Before or at the deadline it is not expired; after it is, and never negative.
    (is (not (timed-wait-expired-p wait 5999)))
    (is (timed-wait-expired-p wait 6000))
    (is (timed-wait-expired-p wait 7000))
    (is (= 0 (timed-wait-remaining wait 7000)))))

(test a-frame-names-the-call-and-what-is-left
  (let ((wait (make-timed-question-wait "call-1" 1000 5000)))
    (let ((frame (attach-wait-frame wait 5250)))
      (is (equal "call-1" (getf frame :call-id)))
      (is (= 750 (getf frame :remaining-ms))))
    ;; Expired: the stream ends.
    (is (null (attach-wait-frame wait 6000)))
    ;; Closed early: also ended.
    (close-timed-wait wait)
    (is (null (attach-wait-frame wait 5250)))))

(test one-call-owns-one-foreground-wait
  (let ((waits (make-hash-table :test #'equal)))
    (register-timed-wait waits "call-1" (make-timed-question-wait "call-1" 1000 0))
    ;; A second wait for the same call is refused.
    (let ((caught nil))
      (handler-case (register-timed-wait waits "call-1" (make-timed-question-wait "call-1" 1000 0))
        (user-question-error (condition) (setf caught (code-of condition))))
      (is (equal "DUPLICATE_WAIT" caught)))
    ;; Releasing closes and drops it, and says whether one was there.
    (is (release-timed-wait waits "call-1"))
    (is (null (gethash "call-1" waits)))
    (is (not (release-timed-wait waits "call-1")))
    ;; After release the call may be waited on again.
    (register-timed-wait waits "call-1" (make-timed-question-wait "call-1" 1000 0))
    (is (not (null (gethash "call-1" waits))))))

(test an-expired-wait-answers-the-timeout-refusal
  (is (equal "ASK_TIMED_OUT" (code-of (timed-out-question "call-1")))))
