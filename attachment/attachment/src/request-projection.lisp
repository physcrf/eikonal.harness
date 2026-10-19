;;;; request-projection.lisp --- the pure request-image geometry
;;;;
;;;; Port of `packages/attachment/attachment/src/request-projection.ts'.  Two
;;;; functions that turn a source raster and a budget into integer dimensions,
;;;; shared by model routes and provider-side request pricing.  Nothing here
;;;; reads an attachment, a store, or a service: the whole file is arithmetic.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A projected size is a plist with two readers
;;;;     `ProjectedDimensions' is `{ width, height }' with no behavior, which is
;;;;     what `(:width W :height H)' is here.
;;;;   `Math.round' is not CL's ROUND
;;;;     The original rounds halves away from zero and CL rounds halves to even,
;;;;     so a projection landing exactly on a half pixel would differ.  The
;;;;     arithmetic is spelled out as `floor(x + 0.5)', which is what
;;;;     `Math.round' computes, and every dimension here is positive.
;;;;
;;;; EIKONAL.HARNESS.LLM.LLM-DEEPSEEK already carries a private copy of these two functions:
;;;; its REQUEST-PRICING and IMAGE-TOKENS are their only callers upstream and the
;;;; attachment package had not landed when that system was ported.  This is the
;;;; canonical home the original gives them; the copy in LLM-DEEPSEEK is not
;;;; moved, because that system is outside this port's file scope.  The two are
;;;; behaviorally identical, and the header there records the same intention.

(in-package #:eikonal.harness.attachment.attachment)

(defun projected-dimensions-width (dimensions)
  "The projected width DIMENSIONS carries."
  (getf dimensions :width))

(defun projected-dimensions-height (dimensions)
  "The projected height DIMENSIONS carries."
  (getf dimensions :height))

(defun %js-round (value)
  "VALUE rounded to the nearest integer, halves away from zero."
  (floor (+ value 0.5)))

(defun request-image-dimensions (width height max-pixels)
  "Aspect-preserving integer dimensions within a hard total-pixel budget.

WIDTH, HEIGHT, and MAX-PIXELS are positive.  The answer rounds inward and never
enlarges: a scale at or above one returns the source unchanged.  Otherwise the
longer edge is floored and the shorter one rounded to the nearest pixel, then the
longer edge is stepped in until the product fits, which is what keeps the result
inside the budget rather than at it."
  (let ((scale (min 1 (sqrt (/ max-pixels (* width height))))))
    (if (eql scale 1)
        (list :width width :height height)
        (if (>= width height)
            (let ((projected-width (max 1 (floor (* width scale)))))
              (let ((projected-height (max 1 (%js-round (/ (* projected-width height) width)))))
                (loop while (and (> (* projected-width projected-height) max-pixels)
                                 (> projected-width 1))
                      do (decf projected-width)
                         (setf projected-height
                               (max 1 (%js-round (/ (* projected-width height) width)))))
                (list :width projected-width :height projected-height)))
            (let ((projected-height (max 1 (floor (* height scale)))))
              (let ((projected-width (max 1 (%js-round (/ (* projected-height width) height)))))
                (loop while (and (> (* projected-width projected-height) max-pixels)
                                 (> projected-height 1))
                      do (decf projected-height)
                         (setf projected-width
                               (max 1 (%js-round (/ (* projected-height width) height)))))
                (list :width projected-width :height projected-height)))))))

(defun long-edge-dimensions (width height long-edge)
  "Aspect-preserving integer dimensions with an exact long edge.

WIDTH, HEIGHT, and LONG-EDGE are positive.  The short edge rounds to the nearest
pixel, as an encoder that resizes by the long edge alone produces.  A long edge
at or above the source returns the source unchanged."
  (if (>= long-edge (max width height))
      (list :width width :height height)
      (if (>= width height)
          (list :width long-edge :height (max 1 (%js-round (/ (* long-edge height) width))))
          (list :width (max 1 (%js-round (/ (* long-edge width) height))) :height long-edge))))
