;;;; detached.lisp --- quiescence tracking for emit-shaped hook runs
;;;;
;;;; Port of `packages/experimental/hook-protocol/src/detached.ts'.
;;;;
;;;; Bridges track a run plus its continuation, pass the tracker signal into
;;;; execution, and drain on disposal so no process or late callback outlives the
;;;; fiber.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A run is a thunk, and draining calls it
;;;;     The original tracks promises and awaits them with `Promise.allSettled'.
;;;;     A synchronous port has no promise, so a run is a zero-argument function
;;;;     whose call performs its side effects; TRACK records it and DRAIN aborts
;;;;     the signal, then calls each tracked run once (absorbing a refusal the way
;;;;     `allSettled' absorbs a rejection) and reports whether any refused.
;;;;   The abort signal is EIKONAL.HARNESS.UTIL.TIMEOUT's
;;;;     `AbortController' is MAKE-ABORT-SIGNAL; `abort(reason)' is
;;;;     ABORT-SIGNAL-ABORT with the reason.

(in-package #:eikonal.harness.hook.hook-protocol)

(defstruct (detached-runs (:constructor %make-detached-runs (signal)))
  "In-flight registry for one bridge's detached hook runs.

SIGNAL is the tracker's abort signal, which every tracked run hands to RUN-HOOK;
RUNS accumulate until DRAIN calls them.  See the module documentation for the
wiring contract."
  (signal nil :read-only t)
  (runs '()))

(defun create-detached-runs ()
  "Create one tracker (one per bridge `apply')."
  (%make-detached-runs (make-abort-signal)))

(defun detached-runs-track (tracker run)
  "Register one detached RUN — the full chain, hook run plus continuation."
  (push run (detached-runs-runs tracker))
  nil)

(defun detached-runs-drain (tracker)
  "Abort the signal, then run every tracked chain once.

Answers two values: whether every run returned normally, and the list of
conditions the refusals raised.  A run tracked while the drain is in progress is
still called: the list is copied once, so a run pushed during the drain is not
part of it.  By then the bridge's listeners are disposed, so nothing can start
one."
  (abort-signal-abort (detached-runs-signal tracker)
                      "hook bridge disposed")
  (let ((runs (reverse (detached-runs-runs tracker)))
        (refusals '()))
    (setf (detached-runs-runs tracker) '())
    (dolist (run runs)
      (handler-case (funcall run)
        (error (condition) (push condition refusals))))
    (values (null refusals) (nreverse refusals))))
