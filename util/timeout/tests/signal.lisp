;;;; signal.lisp --- the abort signal and the fuse

(in-package #:eikonal.harness.util.timeout/tests)

(in-suite timeout-suite)

(test a-fresh-signal-has-not-aborted
  (let ((signal (make-abort-signal)))
    (is (typep signal 'abort-signal))
    (is (not (abort-signal-aborted-p signal)))
    (is (null (abort-signal-reason signal)))))

(test aborting-latches-the-first-reason
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal :first)
    (abort-signal-abort signal :second)
    (is (abort-signal-aborted-p signal))
    (is (eq :first (abort-signal-reason signal)))))

(test a-listener-hears-the-abort-with-its-reason
  (let ((signal (make-abort-signal))
        (heard '()))
    (abort-signal-listen signal (lambda (reason) (push reason heard)))
    (is (null heard))
    (abort-signal-abort signal :gone)
    (is (equal '(:gone) heard))))

(test a-listener-added-after-the-abort-runs-at-once
  ;; the fuse leans on this: a source that was gone before the fuse was built must
  ;; still hand over its reason
  (let ((signal (make-abort-signal))
        (heard '()))
    (abort-signal-abort signal :gone)
    (abort-signal-listen signal (lambda (reason) (push reason heard)))
    (is (equal '(:gone) heard))))

(test unsubscribing-stops-the-listener
  (let ((signal (make-abort-signal))
        (heard '()))
    (funcall (abort-signal-listen signal (lambda (reason) (push reason heard))))
    (abort-signal-abort signal :gone)
    (is (null heard))))

(test a-fuse-follows-the-source-that-fires
  (let* ((first (make-abort-signal))
         (second (make-abort-signal))
         (fused (fuse-abort-signals (list first second))))
    (is (not (abort-signal-aborted-p fused)))
    (abort-signal-abort second :second)
    (is (abort-signal-aborted-p fused))
    (is (eq :second (abort-signal-reason fused)))))

(test a-fuse-latches-the-first-cause
  ;; the fuse must not re-derive its reason from its sources later, because by then
  ;; both have fired and nothing left says which was first
  (let* ((first (make-abort-signal))
         (second (make-abort-signal))
         (fused (fuse-abort-signals (list first second))))
    (abort-signal-abort first :first)
    (abort-signal-abort second :second)
    (is (eq :first (abort-signal-reason fused)))))

(test a-fuse-adopts-a-source-that-was-already-gone
  (let ((gone (make-abort-signal))
        (live (make-abort-signal)))
    (abort-signal-abort gone :gone)
    (is (eq :gone (abort-signal-reason (fuse-abort-signals (list gone live)))))))

(test a-fuse-reads-its-sources-in-order
  ;; with both sources already gone, the order the caller listed them decides, which
  ;; is why MAKE-DEADLINE puts the upstream cancellation before its own timer
  (let ((first (make-abort-signal))
        (second (make-abort-signal)))
    (abort-signal-abort first :first)
    (abort-signal-abort second :second)
    (is (eq :first (abort-signal-reason (fuse-abort-signals (list first second)))))
    (is (eq :second (abort-signal-reason (fuse-abort-signals (list second first)))))))
