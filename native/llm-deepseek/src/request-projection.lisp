;;;; request-projection.lisp --- the request-image geometry
;;;;
;;;; Port of `@deepseek-ai/dsh-attachment` (src/request-projection.ts), which this
;;;; package needs and this port does not otherwise have.  Two pure functions
;;;; live here rather than waiting for the attachment package, because
;;;; REQUEST-PRICING.LISP and IMAGE-TOKENS.LISP are their only callers and the
;;;; whole file is arithmetic: nothing here reads an attachment, a store, or a
;;;; service.  They move to `eikonal.harness.attachment` when that package lands, which is
;;;; the same arrangement EIKONAL.HARNESS.LLM.LLM's attachment-reference accessors are under.
;;;;
;;;;   dimensions  (:width 8 :height 8)
;;;;
;;;; One difference from the original:
;;;;
;;;;   `Math.round` is not CL's ROUND
;;;;     The original rounds halves away from zero and CL rounds halves to even,
;;;;     so a projection that lands exactly on a half pixel would differ.  The
;;;;     arithmetic is spelled out as `floor(x + 0.5)`, which is what
;;;;     `Math.round` computes, and every dimension here is positive.

(in-package #:eikonal.harness.native.llm-deepseek)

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

Small images are not enlarged: a scale at or above one answers the source
unchanged.  Otherwise the longer edge is floored and the shorter one rounded to
the nearest pixel, then the longer edge is stepped in until the product fits,
which is what keeps the result inside the budget rather than at it."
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

The short edge rounds to the nearest pixel, as an encoder that resizes by the
long edge alone produces.  A long edge at or above the source answers the source
unchanged."
  (if (>= long-edge (max width height))
      (list :width width :height height)
      (if (>= width height)
          (list :width long-edge :height (max 1 (%js-round (/ (* long-edge height) width))))
          (list :width (max 1 (%js-round (/ (* long-edge width) height))) :height long-edge))))
