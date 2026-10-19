;;;; ladder.lisp --- the encoding ladder's judgement and the compression bound

(in-package #:eikonal.harness.attachment.attachment-local/tests)

(in-suite attachment-local-suite)

(defun candidate (size)
  "A candidate plist holding SIZE bytes of `:data'."
  (list :data (make-array size :element-type '(unsigned-byte 8) :initial-element 0)))

(test the-first-fitting-candidate-wins-and-later-ones-never-run
  (let ((runs '()))
    (let ((result (encode-first-within-limit
                   (vector (lambda () (push 85 runs) (candidate 400))
                           (lambda () (push 75 runs) (candidate 40)))
                   100)))
      (is (same (candidate 40) result))
      ;; The second candidate ran because the first exceeded the target; a third
      ;; would never run once one fits.
      (is (equal '(85 75) (nreverse runs))))))

(test a-candidate-behind-a-fitting-one-never-runs
  "Laziness is a claim about candidates AFTER the fitting one; the two other tests
only ever place candidates before it."
  (let ((runs '()))
    (let ((result (encode-first-within-limit
                   (vector (lambda () (push 85 runs) (candidate 20))
                           (lambda () (push 75 runs) (candidate 999)))
                   100)))
      (is (same (candidate 20) result))
      (is (equal '(85) (nreverse runs))))))

(test later-candidates-run-only-after-earlier-ones-exceed-the-target
  (let ((runs '()))
    (let ((result (encode-first-within-limit
                   (vector (lambda () (push 85 runs) (candidate 500))
                           (lambda () (push 75 runs) (candidate 400))
                           (lambda () (push 60 runs) (candidate 50)))
                   100)))
      (is (same (candidate 50) result))
      (is (equal '(85 75 60) (nreverse runs))))))

(test an-exhausted-ladder-keeps-the-smallest-output
  (let ((result (encode-first-within-limit
                 (vector (lambda () (candidate 500))
                         (lambda () (candidate 300))
                         (lambda () (candidate 400)))
                 100)))
    (is (is-exhausted-encoding result))
    (is (same (candidate 300) (exhausted-encoding-smallest result)))
    ;; A fitting candidate is never an exhausted result.
    (is (not (is-exhausted-encoding (candidate 10))))))

(test an-empty-ladder-is-refused
  (is (search "at least one candidate"
              (error-text (lambda () (encode-first-within-limit #() 10))))))

(test the-encoding-quality-ladder-is-the-originals
  (is (same #(85 75 60) +image-encoding-qualities+))
  (is (= 0 +webp-encoding-effort+)))

(test the-compression-bound-is-carried-but-has-nothing-to-order
  (let ((limiter (make-compression-limiter 2)))
    (is (= 2 (compression-limiter-concurrency limiter)))
    (is (= 42 (compression-limiter-run limiter (lambda () 42))))))

(test a-compression-failure-preserves-a-condition-and-wraps-anything-else
  (let ((condition (make-condition 'simple-error :format-control "boom")))
    (is (eq condition (compression-failure condition)))
    (is (typep (compression-failure 7) 'simple-error))
    (is (search "non-Error value" (princ-to-string (compression-failure 7))))))
