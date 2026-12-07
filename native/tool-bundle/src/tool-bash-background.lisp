;;;; background.lisp --- generic-task adaptation for background bash process handles
;;;;
;;;; Port of `shell/tool-bash/src/background.ts'.  One background call turns into
;;;; job hooks: a job-owned cancellation signal, a completion that settles with the
;;;; process outcome, and an incremental reader that is empty until a process is
;;;; published.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The preparation runs on a worker thread
;;;;     `processJob' starts an async IIFE and returns its hooks immediately, so
;;;;     the registry's `start' returns an id before the process is published.
;;;;     There is no event loop here, so PROCESS-JOB runs that same body on an
;;;;     SB-THREAD thread: `run' answers its hooks at once and the thread performs
;;;;     the start call, the post-start abort check, and the blocking exit wait.
;;;;     This is the port's reading of "a background job's completion continuation
;;;;     may run on a thread" (LOG.MD §4.4).
;;;;   `start' answers a process directly, because the seam is synchronous
;;;;     Upstream's `start' is `async'; the port's SHELL-START answers the live
;;;;     handle after preparation, so the `await' in the IIFE is that call.  The
;;;;     deferred-publication window survives as the time before the call returns,
;;;;     which the worker thread makes observable.
;;;;   `controller.signal.aborted' is ABORT-SIGNAL-ABORTED-P
;;;;     The job-owned signal is EIKONAL.HARNESS.UTIL.TIMEOUT's signal, and cancellation is
;;;;     one-way, so the `if (controller.signal.aborted) return' idempotence is the
;;;;     signal's own.
;;;;   `Promise.withResolvers' continuations are a JOB-COMPLETION
;;;;     `done' is the completion the registry subscribes to; the worker settles it
;;;;     with the outcome, and a producer-contract violation would be a fail.
;;;;   `String(error)' is the condition's report
;;;;     `error instanceof Error ? error.message : String(error)' is
;;;;     PRINC-TO-STRING here, which reads a condition's report; see
;;;;     EIKONAL.HARNESS.NATIVE.TOOLS's `%error-message' for the same convention.

(in-package #:eikonal.harness.native.tool-bash)

;;; ---------------------------------------------------------------------------
;;; One published process, under a lock
;;; ---------------------------------------------------------------------------

(defstruct (process-cell (:constructor make-process-cell ()))
  "The one process slot a job's worker publishes into and its readers read.

A worker writes it and the tool's reader thread reads it, so the slot is guarded
by a mutex; absence is NIL, the port's `undefined'."
  (lock (eikonal.harness.threads:make-mutex :name "process cell"))
  (process nil))

(defun process-cell-read (cell)
  "CELL's published process, or NIL when preparation has not produced one."
  (eikonal.harness.threads:with-mutex ((process-cell-lock cell))
    (process-cell-process cell)))

(defun process-cell-publish (cell process)
  "Publish PROCESS into CELL, so every later read answers it."
  (eikonal.harness.threads:with-mutex ((process-cell-lock cell))
    (setf (process-cell-process cell) process))
  process)

(defun %failure-detail (value)
  "Best-effort human-readable detail from an arbitrary thrown VALUE.

A condition reports itself; anything else renders through PRINC-TO-STRING."
  (if (typep value 'condition)
      (princ-to-string value)
      (princ-to-string value)))

;;; ---------------------------------------------------------------------------
;;; The outcome vocabulary
;;; ---------------------------------------------------------------------------

(defun process-outcome (proc)
  "Map a settled background process onto the generic task-outcome vocabulary.

`killed' stays `killed' (detail: the signal when one is known), everything else is
`completed' with the exit code as detail.  A nonzero command exit is reported, not
failed, exactly like the foreground rendering.

Answers the plist `(:STATUS :COMPLETED|:KILLED :DETAIL TEXT)' that a job outcome
carries; see EIKONAL.HARNESS.JOBS.JOBS's vocabulary for why the original's discriminated object
is a plist here."
  (if (eq (shell-process-status proc) :killed)
      (list :status :killed
            :detail (if (shell-process-signal proc)
                        (format nil "signal: ~a" (shell-process-signal proc))
                        "killed before exit"))
      (list :status :completed
            :detail (format nil "exit code: ~a" (or (shell-process-exit-code proc) 0)))))

;;; ---------------------------------------------------------------------------
;;; One job's hooks
;;; ---------------------------------------------------------------------------

(defun %run-job (start cancel-signal cell done)
  "Perform one background job's preparation and exit wait, settling DONE.

This is the body of the original's async IIFE: prepare the process, kill it when
cancellation arrived before it was published, await its exit, and map the outcome.
A startup failure settles the record — `killed' when cancellation arrived and no
process was published, `failed' otherwise."
  (let ((outcome
          (handler-case
              (let ((process (funcall start cancel-signal)))
                (process-cell-publish cell process)
                (unwind-protect
                     (when (abort-signal-aborted-p cancel-signal)
                       (shell-process-kill process))
                  ;; The exit wait runs even when the termination request threw, so
                  ;; a late process is still joined.
                  (shell-process-done process))
                (process-outcome process))
            (error (condition)
              (list :status (if (and (abort-signal-aborted-p cancel-signal)
                                    (null (process-cell-read cell)))
                                :killed
                                :failed)
                    :detail (%failure-detail condition))))))
    (job-completion-settle done outcome))
  nil)

(defun process-job (start render-output)
  "Adapt asynchronous shell preparation into job hooks.

START is a function of the job-owned cancellation signal that prepares and
publishes a background process (the port's SYNCHRONOUS SHELL-START).  RENDER-OUTPUT
consumes one published process into the text a read returns.

Answers synchronous job hooks `(:CANCEL FN :DONE COMPLETION :READ-OUTPUT FN)': the
completion settles once preparation, the process, and its exit have all finished,
and the reader is empty until a process is published."
  (let* ((cancel-signal (make-abort-signal))
         (done (make-job-completion))
         (cell (make-process-cell)))
    (eikonal.harness.threads:make-thread
     (lambda () (%run-job start cancel-signal cell done))
     :name "tool-bash background job")
    (list :cancel (lambda (&optional reason)
                    (unless (abort-signal-aborted-p cancel-signal)
                      (abort-signal-abort cancel-signal reason)
                      (let ((process (process-cell-read cell)))
                        (when process (shell-process-kill process)))))
          :done done
          :read-output (lambda ()
                         (let ((process (process-cell-read cell)))
                           (if process (funcall render-output process) ""))))))
