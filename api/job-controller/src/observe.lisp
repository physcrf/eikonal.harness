;;;; observe.lisp --- one job's observation frames
;;;;
;;;; Port of the framing in `packages/api/job-controller/src/observe.ts': the terminal
;;;; status test, the resume-offset check, and the split of one read into frames along
;;;; a soft per-frame byte budget.
;;;;
;;;; Differences from the original:
;;;;   Frames are computed, not yielded
;;;;     The original is an async generator.  `OUTPUT-FRAMES' answers the frames one read
;;;;     produces, in order, so a carrier with timers drives the waiting.
;;;;   A chunk carries its own byte length
;;;;     The original measures `Buffer.byteLength(chunk.text)'; the ring already stores
;;;;     each chunk's UTF-8 length in `:BYTES', which is what these frames measure.

(in-package #:eikonal.harness.api.job-controller)

(defun is-terminal-status-p (status)
  "Whether STATUS ends a job: anything but running or stopping."
  (not (member status '(:running :stopping) :test #'eq)))

(defun observe-offset-valid-p (value)
  "Whether VALUE is a resume offset a stream may start from."
  (and (integerp value) (not (minusp value)) (<= value +max-safe-integer+)))

(defparameter +max-safe-integer+ (- (expt 2 53) 1)
  "The largest integer a JSON number represents exactly.")

(defun %chunk-end (chunk)
  "The absolute offset just past CHUNK."
  (+ (getf chunk :at) (getf chunk :bytes)))

(defun output-frames (chunks next lossy max-frame-bytes)
  "CHUNKS split into output frames along MAX-FRAME-BYTES.

One chunk larger than the budget ships whole: the registry's retention cap is the hard
bound on a single chunk, and splitting one would break a producer's own framing.  The
read's LOSSY marker rides on the first frame that leaves, because it describes the gap
before the read, not each frame.  NEXT is the read's offset past its last chunk, which
the final partial frame carries."
  (let ((frames '())
        (batch '())
        (batch-bytes 0)
        (flagged lossy))
    (dolist (chunk chunks)
      (push chunk batch)
      (incf batch-bytes (getf chunk :bytes))
      (when (>= batch-bytes max-frame-bytes)
        ;; BATCH is pushed, so its first element is the chunk just added.
        (let ((end (%chunk-end (car batch))))
          (push (append (list :type :output
                              :chunks (coerce (nreverse batch) 'vector)
                              :next end)
                        (when flagged (list :lossy t)))
                frames))
        (setf flagged nil
              batch '()
              batch-bytes 0)))
    (when (or batch flagged)
      (push (append (list :type :output
                          :chunks (coerce (nreverse batch) 'vector)
                          :next next)
                    (when flagged (list :lossy t)))
            frames))
    (nreverse frames)))
