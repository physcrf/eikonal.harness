;;;; ladder.lisp --- the encoding ladder's judgement and the compression bound
;;;;
;;;; Port of `encoding.ts` and `compression-limiter.ts`.
;;;;
;;;; The ladder is a list of lazy encoders ordered from the highest quality to
;;;; the lowest; the first output that fits the byte target wins, and when none
;;;; fits the smallest completed output is kept.  The encoders themselves are
;;;; supplied by a caller — upstream's are `sharp' pipelines — so this file is the
;;;; judgement over them and carries no raster work of its own.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A candidate is a plist and an exhausted result is a structure
;;;;     Upstream distinguishes the two by `'smallest' in result'.  A plist
;;;;     cannot carry that test, so the smallest completed output is wrapped in an
;;;;     EXHAUSTED-ENCODING structure and IS-EXHAUSTED-ENCODING is a TYPEP.
;;;;   A task is a function and the limiter has nothing to order
;;;;     `CompressionLimiter.run' keeps at most N tasks active and queues the
;;;;     rest.  A synchronous port has no window in which a second task could be
;;;;     active — a task returns before the next call begins — so no queue can
;;;;     form and the bound cannot be reached.  The concurrency is still resolved
;;;;     and validated by the service, because a deployment reads it, and
;;;;     COMPRESSION-LIMITER carries it beside the call that has nothing to
;;;;     order; the queueing itself is not ported, which is the same reading the
;;;;     sibling providers record for their operation chains.
;;;;   A rejection reason is a condition
;;;;     `compressionFailure' normalizes a non-Error rejection.  A Common Lisp
;;;;     signal is always a condition, so the normalization only has to build one
;;;;     for a value that is not, which is what COMPRESSION-FAILURE does.  The
;;;;     port's sentence appends the rejected value where the original's ends at
;;;;     "non-Error value." — the port has one place to look, and no consumer
;;;;     matches the sentence.

(in-package #:eikonal.harness.attachment.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The ladder
;;; ---------------------------------------------------------------------------

(defparameter +image-encoding-qualities+ #(85 75 60)
  "The shared quality ladder, highest first.

Spaced so each step buys a real size reduction.  A general vector, which is how a
JSON array is spelled here.")

(defconstant +webp-encoding-effort+ 0
  "Fixed lossy-WebP effort: a deeper search costs three to four times the encode
time for about five percent of size.")

(defstruct (exhausted-encoding
            (:constructor make-exhausted-encoding (smallest)))
  "Every ladder output at one size exceeded the byte target.

SMALLEST is the smallest output produced, which is what the caller keeps."
  (smallest nil :read-only t))

(defun is-exhausted-encoding (result)
  "Whether RESULT is an EXHAUSTED-ENCODING rather than a fitting candidate."
  (typep result 'exhausted-encoding))

(defun %candidate-bytes (candidate)
  "The encoded length CANDIDATE carries, CANDIDATE being a `(:data …)' plist."
  (length (getf candidate :data)))

(defun encode-first-within-limit (attempts max-bytes)
  "Run ATTEMPTS in order and answer the first output within MAX-BYTES.

ATTEMPTS is a vector of functions of no arguments, each answering a candidate
plist whose `:data' is its complete encoded bytes.  The first candidate that fits
is answered as it stands; when every candidate exceeds MAX-BYTES the smallest
completed output is answered wrapped in an EXHAUSTED-ENCODING.  Later candidates
run only after every earlier one exceeded the target, which is what keeps the
ladder lazy.  An empty ladder is a programming error, exactly as upstream."
  (when (zerop (length attempts))
    (error "image encoding requires at least one candidate"))
  (let ((smallest (funcall (aref attempts 0))))
    (if (<= (%candidate-bytes smallest) max-bytes)
        smallest
        (loop for index from 1 below (length attempts)
              for candidate = (funcall (aref attempts index))
              when (<= (%candidate-bytes candidate) max-bytes)
                return candidate
              when (< (%candidate-bytes candidate) (%candidate-bytes smallest))
                do (setf smallest candidate)
              finally (return (make-exhausted-encoding smallest))))))

;;; ---------------------------------------------------------------------------
;;; The instance compression bound
;;; ---------------------------------------------------------------------------

(defun compression-failure (reason)
  "REASON as a condition suitable for re-signalling.

A condition is answered as it stands, so its identity survives; any other value
becomes a SIMPLE-ERROR carrying its printed form, which is what upstream's
`compressionFailure' builds for a non-Error rejection."
  (if (typep reason 'condition)
      reason
      (make-condition 'simple-error
                      :format-control "Image compression task rejected with a non-Error value: ~s"
                      :format-arguments (list reason))))

(defstruct (compression-limiter
            (:constructor make-compression-limiter (concurrency)))
  "The instance's resolved native-transformation bound.

Upstream also owns the FIFO queue behind that bound; see the file header for why a
synchronous port has no queue to keep, and for why the resolved number is still
carried."
  (concurrency 1 :type (integer 1 8)))

(defun compression-limiter-run (limiter task)
  "Run TASK, a function of no arguments, and answer its value.

The original occupies one of the limiter's CONCURRENCY slots until the task
settles.  Here the task has already returned by the time this returns, so the
call is the task and the number of slots is never consulted."
  (declare (ignore limiter))
  (funcall task))
