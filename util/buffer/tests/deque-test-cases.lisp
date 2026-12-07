;;;; deque.lisp --- order, growth, compaction, and release

(in-package #:eikonal.harness.util.deque/tests)

(in-suite deque-suite)

(test appended-entries-come-out-in-fifo-order
  (let ((deque (make-instance 'deque)))
    (is (= 0 (deque-size deque)))
    (is (null (deque-pop-front deque)))
    (deque-push-back deque 1)
    (deque-push-back deque 2)
    (is (= 2 (deque-size deque)))
    (is (= 1 (deque-pop-front deque)))
    (is (= 2 (deque-pop-front deque)))
    (is (= 0 (deque-size deque)))))

(test a-prepended-entry-goes-before-the-existing-head
  (let ((deque (make-instance 'deque)))
    (deque-push-back deque 3)
    (deque-push-front deque 2)
    (deque-push-front deque 1)
    (is (equal '(1 2 3)
               (list (deque-pop-front deque)
                     (deque-pop-front deque)
                     (deque-pop-front deque))))))

(test appending-through-the-storage-boundary-does-not-grow
  ;; eight pushes, six pops, then nine more: the tail wraps past the end of the
  ;; storage, which is what a ring is for
  (let ((deque (make-instance 'deque)))
    (loop for value from 0 below 8 do (deque-push-back deque value))
    (loop for value from 0 below 6 do (is (= value (deque-pop-front deque))))
    (loop for value from 8 to 16 do (deque-push-back deque value))
    (loop for value from 6 to 16 do (is (= value (deque-pop-front deque))))))

(test order-survives-wrapping-growth-and-sparse-compaction
  (let ((deque (make-instance 'deque)))
    (loop for value from 0 below 32 do (deque-push-back deque value))
    (loop for value from 0 below 24 do (is (= value (deque-pop-front deque))))
    ;; the live entries fell to a quarter of the storage, so it halved
    (is (= 16 (length (storage deque))))
    (loop for value from 32 below 128 do (deque-push-back deque value))
    (loop for value from 24 below 128 do (is (= value (deque-pop-front deque))))
    (is (= 0 (deque-size deque)))
    (is (= 16 (length (storage deque))))))

(test a-removed-entry-is-released-before-compaction
  (let ((deque (make-instance 'deque))
        (removed (list :removed)))
    (deque-push-back deque removed)
    (deque-push-back deque (list :kept))
    (is (eq removed (deque-pop-front deque)))
    ;; one entry left of sixteen slots: the storage is not compacted, and the
    ;; slot the entry occupied no longer holds it
    (is (not (find removed (storage deque) :test #'eq)))
    (is (= 16 (length (storage deque))))))

(test clear-drops-the-grown-storage-and-the-deque-stays-usable
  (let ((deque (make-instance 'deque))
        (retained (list :retained)))
    (deque-push-back deque retained)
    (loop for index from 1 below 64 do (deque-push-back deque (list index)))
    (let ((grown (storage deque)))
      (deque-clear deque)
      (is (= 0 (deque-size deque)))
      (is (null (deque-pop-front deque)))
      (is (not (eq grown (storage deque))))
      (is (not (find retained (storage deque) :test #'eq)))
      (is (= 16 (length (storage deque)))))
    (let ((value (list :after)))
      (deque-push-back deque value)
      (is (eq value (deque-pop-front deque))))))

(test size-distinguishes-a-nil-entry-from-an-empty-deque
  (let ((deque (make-instance 'deque)))
    (deque-push-back deque nil)
    (is (= 1 (deque-size deque)))
    (is (null (deque-pop-front deque)))
    (is (= 0 (deque-size deque)))))


(defun eikonal.harness.util.buffer/tests::run-tests ()
  "Run the buffer and deque suites."
  (let ((buffer (run 'eikonal.harness.util.buffer/tests::buffer-suite))
        (deque (run 'eikonal.harness.util.buffer/tests::deque-suite)))
    (explain! buffer)
    (explain! deque)
    (unless (and (results-status buffer) (results-status deque))
      (error "buffer/deque tests failed."))))
