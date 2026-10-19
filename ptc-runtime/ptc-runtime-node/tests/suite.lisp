;;;; suite.lisp --- bounds and process invalidation

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime-node/tests)

(def-suite ptc-runtime-node-suite :description "The Node PTC provider's decisions.")

(in-suite ptc-runtime-node-suite)

;;; ---------------------------------------------------------------------------
;;; Bounds
;;;

(test the-defaults-fill-a-bare-configuration
  (let ((resolved (resolve-node-config '())))
    (is (eq :per-call (getf resolved :execution-mode)))
    (is (= 120000 (getf resolved :timeout-ms)))
    (is (= 600000 (getf resolved :max-timeout-ms)))
    (is (= 67108864 (getf resolved :max-output-bytes)))
    (is (= 512 (getf resolved :max-old-generation-size-mb)))
    (is (= 134217728 (getf resolved :max-message-bytes)))
    (is (= 128 (getf resolved :max-pending-calls)))
    (is (= 3000 (getf resolved :grace-ms)))))

(test a-stated-bound-overrides-its-default
  (let ((resolved (resolve-node-config (list :execution-mode :persistent-in-memory
                                            :timeout-ms 5000))))
    (is (eq :persistent-in-memory (getf resolved :execution-mode)))
    (is (= 5000 (getf resolved :timeout-ms)))
    ;; The rest keep their defaults.
    (is (= 3000 (getf resolved :grace-ms)))))

(test impossible-bounds-are-refused-by-name
  (is (search "timeout-ms must be positive" (refusal-of (lambda () (resolve-node-config (list :timeout-ms 0))))))
  (is (search "grace-ms must be positive" (refusal-of (lambda () (resolve-node-config (list :grace-ms -5))))))
  ;; The timer range, the frame header's room, and the 32-bit frame length each have a rule.
  (is (search "exceeds the supported timer range"
              (refusal-of (lambda () (resolve-node-config (list :timeout-ms 3000000000))))))
  (is (search "maxOutputBytes must be an integer of at least 4"
              (refusal-of (lambda () (resolve-node-config (list :max-output-bytes 3))))))
  (is (search "maxMessageBytes must fit an unsigned 32-bit frame length"
              (refusal-of (lambda () (resolve-node-config (list :max-message-bytes 5000000000))))))
  (is (search "max-pending-calls must be an integer"
              (refusal-of (lambda () (resolve-node-config (list :max-pending-calls 1.5))))))
  ;; The execution mode is a closed choice.
  (is (search "executionMode must be per-call or persistent-in-memory"
              (refusal-of (lambda () (resolve-node-config (list :execution-mode :daemon)))))))

;;; ---------------------------------------------------------------------------
;;; Policy invalidation
;;;

(test a-mode-change-invalidates-only-processes-of-that-session-with-a-different-mode
  (let* ((processes (make-policy-processes))
         (released '()))
    (policy-process-register processes :session-id "s1" :mode :workspace-write
                              :release (lambda () (push :s1-old released)))
    (policy-process-register processes :session-id "s1" :mode :danger-full-access
                              :release (lambda () (push :s1-new released)))
    (policy-process-register processes :session-id "s2" :mode :workspace-write
                              :release (lambda () (push :s2 released)))
    (let ((invalidated (policy-process-invalidate-for-mode-change processes "s1"
                                                                  :danger-full-access)))
      ;; Only the process that ran under a *different* mode is invalidated.
      (is (= 1 (length invalidated)))
      (is (eq :workspace-write (getf (first invalidated) :mode))))
    ;; Waiting releases exactly the invalidated process.
    (is (= 1 (policy-process-wait processes "s1")))
    (is (equal '(:s1-old) released))
    ;; The released process is dropped; the other two (the already-matching one and the
    ;; other session's) stay tracked, and a second wait has nothing left to release.
    (is (= 2 (policy-process-count processes)))
    (is (zerop (policy-process-wait processes "s1")))))

(test a-release-is-idempotent-and-a-failure-stays-retryable
  (let* ((processes (make-policy-processes))
         (calls 0)
         (fail-first t))
    (policy-process-register processes :session-id "s1" :mode :workspace-write
                              :release (lambda ()
                                         (incf calls)
                                         (when fail-first
                                           (setf fail-first nil)
                                           (error "cleanup failed"))))
    (policy-process-invalidate-for-mode-change processes "s1" :danger-full-access)
    ;; A failed release propagates: admitting another program while the old one still runs
    ;; would execute under a revoked policy.
    (is (equal "cleanup failed" (refusal-of (lambda () (policy-process-wait processes "s1")))))
    (is (= 1 calls))
    ;; The failure is not cached, so the next wait retries and succeeds.
    (is (= 1 (policy-process-wait processes "s1")))
    (is (= 2 calls))
    ;; A released process is gone: another wait releases nothing and calls nothing.
    (is (zerop (policy-process-wait processes "s1")))
    (is (= 2 calls))))

(test a-process-without-a-session-is-not-tracked
  (let ((processes (make-policy-processes)))
    ;; A process with no session has no mode to invalidate it from, so it is not tracked.
    (let ((remove (policy-process-register processes :mode :workspace-write
                                           :release (lambda () nil))))
      (funcall remove))
    (is (zerop (policy-process-count processes)))
    ;; Nor does a session-less invalidation find anything.
    (is (null (policy-process-invalidate-for-mode-change processes nil :danger-full-access)))
    (is (zerop (policy-process-wait processes nil)))))

(eikonal.harness.util.test-support:define-test-runner run-tests ptc-runtime-node-suite "Harness Node PTC provider Common Lisp port")
