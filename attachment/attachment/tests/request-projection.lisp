;;;; request-projection.lisp --- the request-image geometry cases
;;;;
;;;; Port of `tests/request-projection.spec.ts'.  The original's `it.each' table
;;;; of four landscape and square sources becomes one case that walks the table,
;;;; so the same assertions run over the same inputs.

(in-package #:eikonal.harness.attachment.attachment/tests)

(in-suite attachment-suite)

(test projects-a-source-under-640000-pixels-inward
  (dolist (case '((4096 4096 800 800)
                  (4096 2048 1130 565)
                  (3840 2160 1066 600)
                  (320 240 320 240)))
    (destructuring-bind (width height expected-width expected-height) case
      (let ((projected (request-image-dimensions width height 640000)))
        (is (eql expected-width (projected-dimensions-width projected)))
        (is (eql expected-height (projected-dimensions-height projected)))
        (is (<= (* (projected-dimensions-width projected)
                   (projected-dimensions-height projected))
                640000))))))

(test projects-a-portrait-within-the-same-total-pixel-budget
  (let ((projected (request-image-dimensions 2160 3840 640000)))
    (is (eql 600 (projected-dimensions-width projected)))
    (is (eql 1066 (projected-dimensions-height projected)))
    (is (<= (* (projected-dimensions-width projected)
               (projected-dimensions-height projected))
            640000))))

(test rounds-a-portrait-inward-when-integer-aspect-rounding-crosses-the-cap
  (let ((projected (request-image-dimensions 2 4 5)))
    (is (eql 1 (projected-dimensions-width projected)))
    (is (eql 2 (projected-dimensions-height projected)))))

(test keeps-the-long-edge-exact-and-rounds-the-short-edge
  (let ((projected (long-edge-dimensions 8000 40 4096)))
    (is (eql 4096 (projected-dimensions-width projected)))
    (is (eql 20 (projected-dimensions-height projected))))
  (let ((projected (long-edge-dimensions 10000 100 4096)))
    (is (eql 4096 (projected-dimensions-width projected)))
    (is (eql 41 (projected-dimensions-height projected))))
  (let ((projected (long-edge-dimensions 1080 2400 1862)))
    (is (eql 838 (projected-dimensions-width projected)))
    (is (eql 1862 (projected-dimensions-height projected))))
  (let ((projected (long-edge-dimensions 1 9000 4096)))
    (is (eql 1 (projected-dimensions-width projected)))
    (is (eql 4096 (projected-dimensions-height projected)))))

(test never-enlarges-a-source-at-or-below-the-long-edge
  (let ((projected (long-edge-dimensions 320 240 320)))
    (is (eql 320 (projected-dimensions-width projected)))
    (is (eql 240 (projected-dimensions-height projected))))
  (let ((projected (long-edge-dimensions 320 240 4096)))
    (is (eql 320 (projected-dimensions-width projected)))
    (is (eql 240 (projected-dimensions-height projected)))))
