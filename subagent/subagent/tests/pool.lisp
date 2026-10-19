;;;; pool.lisp --- the activation pool's capacity slots

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; The activation pool
;;;

(test a-pool-reserves-up-to-its-capacity-and-refuses-beyond-it
  (let ((pool (make-activation-pool)))
    (is (zerop (activation-pool-count pool)))
    (let ((release (activation-pool-reserve pool 2)))
      (is (= 1 (activation-pool-count pool)))
      (activation-pool-reserve pool 2)
      (is (= 2 (activation-pool-count pool)))
      ;; A third reservation is refused with the documented message and code.
      (handler-case
          (progn (activation-pool-reserve pool 2)
                 (fail "the pool should have refused a third slot"))
        (subagent-error (condition)
          (is (eq :activation-limit-reached (subagent-error-code condition)))
          (is (search "active child limit: 2" (subagent-error-message condition)))
          (is (search "wait for an existing child to finish" (subagent-error-message condition)))))
      ;; Releasing frees the slot, and releasing again is a no-op.
      (funcall release)
      (is (= 1 (activation-pool-count pool)))
      (funcall release)
      (is (= 1 (activation-pool-count pool)))
      (activation-pool-reserve pool 2)
      (is (= 2 (activation-pool-count pool))))))

(test a-pool-runs-out-through-uninterrupted-links-only
  ;; Two pools are independent: sharing is decided by the chain, not globally.
  (let ((parent (make-activation-pool))
        (other (make-activation-pool)))
    (activation-pool-reserve parent 1)
    (activation-pool-reserve other 1)
    (is (= 1 (activation-pool-count parent)))
    (is (= 1 (activation-pool-count other)))))
