;;;; rows.lisp --- the per-session job roster a browser observes
;;;;
;;;; Port of the decision half of `packages/api/job-controller/src/rows.ts': which
;;;; lifecycle events refresh the roster, and what one frame carries.
;;;;
;;;; Differences from the original:
;;;;   Frames are computed from a supplied event stream
;;;;     The original is an async generator that waits, sleeps for its coalescing
;;;;     window, and yields.  This port answers the frames one burst of events produces,
;;;;     so a carrier with its own timers drives the waiting and the caller can test the
;;;;     rule — one frame per coalesced burst — without a clock.
;;;;   The registry is an argument
;;;;     `JOB-ROWS-FRAME' takes a lister of `(SESSION)` answering the visible jobs, which
;;;;     is the registry's own `list'.

(in-package #:eikonal.harness.api.job-controller)

(defparameter +default-observe-flush-ms+ 100
  "Default coalescing window between reads.")

(defparameter +default-observe-max-frame-bytes+ 65536
  "Default soft byte budget per observation output frame.")

(defun job-controller-config (config)
  "CONFIG resolved to the controller's own policy.

Both values are natural numbers of at least one; the original's schema fills the
defaults before the controller reads them, so this function fills them too."
  (let ((flush (or (getf config :observe-flush-ms) +default-observe-flush-ms+))
        (frame (or (getf config :observe-max-frame-bytes) +default-observe-max-frame-bytes+)))
    (unless (and (integerp flush) (plusp flush))
      (error "job-controller: observeFlushMs must be a natural number of at least 1"))
    (unless (and (integerp frame) (plusp frame))
      (error "job-controller: observeMaxFrameBytes must be a natural number of at least 1"))
    (list :observe-flush-ms flush :observe-max-frame-bytes frame)))

(defun job-row-event-p (event session)
  "Whether EVENT refreshes SESSION's roster.

An output append never does: the settled projection already carries the final byte
count.  A lifecycle event does when it belongs to this session or to no session, which
is the set this session can see."
  (let ((type (getf event :type))
        (owner (getf event :owner)))
    (and (member type '(:registered :progress :stopping :settled :removed) :test #'eq)
         (or (null owner) (equal owner session)))))

(defun job-rows-frame (list-jobs session)
  "The frame one roster generation carries.

LIST-JOBS is called with SESSION and answers the visible jobs, as the registry's own
`list` does."
  (list :type :rows :jobs (funcall list-jobs session)))

(defun job-rows-frames (events list-jobs session &key (initial t))
  "The frames a burst of EVENTS produces.

The first frame is always the open frame; every burst of roster-refreshing events
produces exactly one more, because the carrier coalesces them."
  (let ((frames '())
        (dirty nil))
    (when initial
      (push (job-rows-frame list-jobs session) frames))
    (dolist (event events)
      (when (job-row-event-p event session)
        (setf dirty t)))
    (when dirty
      (push (job-rows-frame list-jobs session) frames))
    (nreverse frames)))
