;;;; image-tokens.lisp --- DeepSeek vision-token accounting
;;;;
;;;; Port of `common/image-tokens.ts`, the provider's published image-token
;;;; calculator in its current `v41` configuration.  The provider scales an image
;;;; below 544x544 total pixels up, aligns it to a 14px-patch grid, downsamples
;;;; 3:1 per axis into token cells, and caps one image at 1024 tokens by solving
;;;; the largest aspect-preserving grid inside that budget.  The count is exact:
;;;; this configuration has no alignment pad and no aspect-ratio clamp.
;;;;
;;;; One thing is worth naming, because it is the only reason this file looks the
;;;; way it does:
;;;;
;;;;   Division is double division
;;;;     The original has one number type, so `height / width` rounds once and
;;;;     `Math.sqrt(MIN_PIXELS / pixels)` rounds twice.  CL division of two
;;;;     integers is exact, which would give a different last bit, so every
;;;;     division the original performs on numbers is written here with its
;;;;     operands coerced to DOUBLE-FLOAT.  The results then agree to the bit,
;;;;     which matters because a token count that is off by one is off by one in
;;;;     a price.
;;;;
;;;; A non-convergent or over-budget solve is a programming error rather than a
;;;; provider failure: every pass is a projection, so a second identical pass is
;;;; a fixpoint, and the closed-form solve stays inside the budget for every
;;;; positive geometry.  Both guards signal the original's message.

(in-package #:dsh.llm.llm-deepseek)

(defconstant +patch-size+ 14
  "Vision patch edge in pixels.")

(defconstant +downsample-ratio+ 3
  "Per-axis patch-to-token downsampling ratio.")

(defconstant +max-image-tokens+ 1024
  "Provider cap on tokens for one request image.")

(defconstant +min-image-pixels+ 295936
  "Total-pixel floor, 544x544, below which an image is scaled up.")

(defconstant +cell-size+ 42
  "Pixels covered by one token cell along either axis, 14 x 3.")

(defun %int-div (value divisor)
  "VALUE divided by DIVISOR, rounded down."
  (floor (/ value divisor)))

(defun %ceil-div (value divisor)
  "VALUE divided by DIVISOR, rounded up."
  (floor (/ (+ value (1- divisor)) divisor)))

(defun %grid-tokens (grid-height grid-width)
  "Token count of one grid: every row carries a separator, plus two framing tokens."
  (+ (* grid-height (1+ grid-width)) 2))

(defun %grid-cells (padded-length)
  "Token-cell count along one padded pixel axis."
  (%ceil-div (%int-div padded-length +patch-size+) +downsample-ratio+))

(defun %resize (grid-height grid-width best-height best-width num-tokens)
  "One solved grid, as the plist this file passes around."
  (list :grid-height grid-height
        :grid-width grid-width
        :best-height best-height
        :best-width best-width
        :num-tokens num-tokens))

(defun %resize-num-tokens (resize) (getf resize :num-tokens))
(defun %resize-best-width (resize) (getf resize :best-width))
(defun %resize-best-height (resize) (getf resize :best-height))

(defun %solve-resize-ratio (height width budget)
  "Solve the largest grid within BUDGET tokens preserving the aspect ratio.

The closed form comes from the provider's own calculator: one row of a grid
costs `gridWidth + 1` tokens, so inverting `gridHeight * (gridWidth + 1) + 2`
for a fixed aspect ratio is a quadratic."
  (let* ((aspect (/ (coerce height 'double-float) (coerce width 'double-float)))
         (ideal-grid-width (- (sqrt (+ (/ (coerce (- budget 2) 'double-float) aspect) 0.25d0))
                              0.5d0))
         (ideal-grid-height (* ideal-grid-width aspect))
         (best-height nil)
         (best-width nil))
    (cond ((< ideal-grid-width 1)
           (let ((solved-grid-width 1)
                 (solved-grid-height (%int-div (- budget 2) 2)))
             (setf best-width (* solved-grid-width +cell-size+))
             (setf best-height (* solved-grid-height +cell-size+))))
          ((< ideal-grid-height 1)
           (let ((solved-grid-height 1)
                 (solved-grid-width (1- (%int-div (- budget 2) 1))))
             (setf best-width (* solved-grid-width +cell-size+))
             (setf best-height (* solved-grid-height +cell-size+))))
          (t (let* ((solved-grid-width (truncate ideal-grid-width))
                    (solved-grid-height (truncate ideal-grid-height))
                    (scale (min (/ (coerce (* solved-grid-width +cell-size+) 'double-float)
                                   (coerce width 'double-float))
                                (/ (coerce (* solved-grid-height +cell-size+) 'double-float)
                                   (coerce height 'double-float)))))
               (setf best-width (* (truncate (/ (* width scale) +patch-size+)) +patch-size+))
               (setf best-height (* (truncate (/ (* height scale) +patch-size+)) +patch-size+)))))
    (%resize (%grid-cells best-height)
             (%grid-cells best-width)
             best-height
             best-width
             (%grid-tokens (%grid-cells best-height) (%grid-cells best-width)))))

(defun %safe-resize (height width padded-height padded-width)
  "Project padded pixel dimensions onto the largest in-budget token grid."
  (let ((direct (%resize (%grid-cells padded-height)
                         (%grid-cells padded-width)
                         padded-height
                         padded-width
                         (%grid-tokens (%grid-cells padded-height) (%grid-cells padded-width)))))
    (if (<= (%resize-num-tokens direct) +max-image-tokens+)
        direct
        (let ((solved (%solve-resize-ratio height width +max-image-tokens+)))
          (when (> (%resize-num-tokens solved) +max-image-tokens+)
            (error "deepseek image tokens: no grid fits the token budget for ~ax~a" width height))
          solved))))

(defun %resize-once (width height)
  "One scale-pad-project pass; the caller iterates it to a fixpoint."
  (let* ((scaled-width width)
         (scaled-height height)
         (pixels (* scaled-width scaled-height)))
    (when (and (< pixels +min-image-pixels+) (plusp pixels))
      (let ((scale (sqrt (/ (coerce +min-image-pixels+ 'double-float)
                            (coerce pixels 'double-float)))))
        (setf scaled-width (truncate (* scaled-width scale)))
        (setf scaled-height (truncate (* scaled-height scale)))))
    (let ((padded-width (* (%ceil-div scaled-width +patch-size+) +patch-size+))
          (padded-height (* (%ceil-div scaled-height +patch-size+) +patch-size+)))
      (%safe-resize scaled-height scaled-width padded-height padded-width))))

(defun %same-resize-p (a b)
  "Whether A and B describe the same grid and the same projected dimensions."
  (and (= (%resize-num-tokens a) (%resize-num-tokens b))
       (= (%resize-best-width a) (%resize-best-width b))
       (= (%resize-best-height a) (%resize-best-height b))
       (= (getf a :grid-width) (getf b :grid-width))
       (= (getf a :grid-height) (getf b :grid-height))))

(defun deepseek-request-image-dimensions (width height)
  "The request dimensions to encode so the provider keeps the whole image.

The source itself when its patch-padded grid fits the token cap, otherwise the
source aspect ratio at the solved grid's long edge.  The provider pads the short
edge to whole patches on its side, and rounding the aspect-preserving short edge
can change the token count from the source's solved grid, which is why request
pricing uses the dimensions sent rather than the dimensions solved."
  (let ((padded-width (* (%ceil-div width +patch-size+) +patch-size+))
        (padded-height (* (%ceil-div height +patch-size+) +patch-size+)))
    (if (<= (%grid-tokens (%grid-cells padded-height) (%grid-cells padded-width))
            +max-image-tokens+)
        (list :width width :height height)
        (let ((solved (%solve-resize-ratio height width +max-image-tokens+)))
          (long-edge-dimensions width height
                                (if (>= width height)
                                    (%resize-best-width solved)
                                    (%resize-best-height solved)))))))

(defun deepseek-image-tokens (width height)
  "The vision tokens DeepSeek charges for one request image.

The result is at most +MAX-IMAGE-TOKENS+.  The exit is a RETURN-FROM rather than
a LOOP RETURN, because the guard below it would otherwise run on the converged
path too."
  (let ((result (%resize-once width height)))
    (loop for iteration from 1 below 10
          do (let ((next (%resize-once (%resize-best-width result) (%resize-best-height result))))
               (when (%same-resize-p next result)
                 (return-from deepseek-image-tokens (%resize-num-tokens result)))
               (setf result next)))
    (error "deepseek image tokens: resize did not converge for ~ax~a" width height)))
