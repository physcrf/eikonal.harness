;;;; seq-ranges.lisp --- lossless range encoding for stored source sequences

(in-package #:dsh.core.session/tests)

(in-suite session-suite)

(defparameter +max-safe+ 9007199254740991
  "2^53-1, spelled out so a test can build a boundary value without importing it.")

(test round-trips-every-shape-of-source-sequence
  (dolist (values (list (vector)
                        (vector 5)
                        (vector 10 11 12 13 14)
                        (vector 16 17 100 200 201 202 203)
                        ;; Not increasing: stored verbatim, because the writer's
                        ;; job is to be lossless and the reader enforces order.
                        (vector 3 2)
                        (vector (1- +max-safe+) 0 (- +max-safe+ 2))))
    (is (equalp values (decode-seq-ranges (encode-seq-ranges values))))))

(test encodes-only-profitable-increasing-runs
  ;; A run of three or more becomes one pair; one or two stay as numbers.
  (is (equalp (vector 1 (vector 3 5) 7) (encode-seq-ranges (vector 1 3 4 5 7))))
  (is (equalp (vector 1 3 4 7) (encode-seq-ranges (vector 1 3 4 7))))
  (is (equalp (vector 3 2) (encode-seq-ranges (vector 3 2)))))

(test imposes-no-persistence-only-length-limit
  ;; The bound belongs to the owning event, not to the encoder, so a million
  ;; consecutive sequences encode to one pair.
  (let ((values (make-array 1000001)))
    (loop for index from 0 below 1000001 do (setf (aref values index) index))
    (is (equalp (vector (vector 0 1000000)) (encode-seq-ranges values)))))

(test rejects-malformed-or-impossible-expansions
  (is (signalled-with "must be an array" (lambda () (decode-seq-ranges "nope"))))
  (is (signalled-with "non-negative safe integers" (lambda () (decode-seq-ranges (vector -1)))))
  (is (signalled-with "range entries must be"
                      (lambda () (decode-seq-ranges (vector (vector 1))))))
  (is (signalled-with "start <= end" (lambda () (decode-seq-ranges (vector (vector 4 2))))))
  (is (signalled-with "strictly increasing"
                      (lambda () (decode-seq-ranges (vector (vector 2 5) (vector 4 7))))))
  (is (signalled-with "exceeds its event sequence"
                      (lambda () (decode-seq-ranges (vector 0) 0))))
  (is (signalled-with "exceeds its event sequence"
                      (lambda () (decode-seq-ranges (vector (vector 0 10)) 10)))))
