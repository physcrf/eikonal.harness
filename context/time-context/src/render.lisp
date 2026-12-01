;;;; render.lisp --- the text one time-context reading renders
;;;;
;;;; Port of `renderText' in `packages/context/time-context/src/index.ts'.

(in-package #:eikonal.harness.context.time-context)

(alexandria:define-constant +default-refresh-interval-ms+ 600000
  :test #'equalp
  :documentation "Minimum milliseconds between durable injections in one session.")

(defun validate-refresh-interval (refresh-interval-ms)
  "Signals unless REFRESH-INTERVAL-MS is a non-negative integer."
  (unless (and (integerp refresh-interval-ms) (not (minusp refresh-interval-ms)))
    (error "time-context: refreshIntervalMs must be a non-negative safe integer"))
  refresh-interval-ms)

(defun render-time-text (epoch-ms turn step previous-ms zone &key (browser-text ""))
  "The reading one eligible step appends to the request history.

PREVIOUS-MS is the preceding sample's time, or NIL when there is none."
  (let ((elapsed (if previous-ms
                     (format-duration (- epoch-ms previous-ms))
                     "unavailable"))
        (baseline (if (= step 1) "model-visible message" "step context")))
    (format nil "Time sampled while preparing turn ~a, step ~a: ~a~%~a~%Elapsed since the preceding ~a: ~a."
            turn step (format-timestamp epoch-ms zone) browser-text baseline elapsed)))
