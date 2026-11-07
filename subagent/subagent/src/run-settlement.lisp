;;;; run-settlement.lisp --- one one-shot run into a background-Task outcome
;;;;
;;;; Port of `packages/subagent/subagent/src/run-settlement.ts'.  Only the
;;;; one-shot background path uses Jobs; continuable children have no Task, no
;;;; per-message result, and no Task cancellation.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The run's result is awaited through a completion, not a promise
;;;;     `await run.result' becomes JOB-COMPLETION-AWAIT, which answers the value,
;;;;     the rejection, and whether it settled; a rejection is the failure arm
;;;;     the original's `catch' covers.
;;;;   A stop reason renders the way `String(reason)' renders it
;;;;     A known reason is a keyword here, and `String' of the original's string
;;;;     is the same spelling, so a keyword is rendered by its downcased name.
;;;;   A subagent error renders through its report
;;;;     `String(error)' prefixes an `Error' with `Error: '; PRINC-TO-STRING of a
;;;;     condition writes its report, so a failure detail is the same sentence
;;;;     without that prefix — the rendering EIKONAL.HARNESS.INTERACTION.COMMANDS records.
;;;;   The outcome is a plist
;;;;     `JobOutcome' is a plist keyed by keyword kebab-case, as EIKONAL.HARNESS.JOBS.JOBS
;;;;     reads one.

(in-package #:eikonal.harness.subagent.subagent)

(defun %stop-reason-text (reason)
  "REASON rendered the way the original's `String(stopReason)' renders it."
  (cond ((null reason) "null")
        ((keywordp reason) (string-downcase (symbol-name reason)))
        ((stringp reason) reason)
        (t (princ-to-string reason))))

(defun %final-text (blocks)
  "Flatten BLOCKS to the task's final text, keeping only text blocks."
  (apply #'concatenate 'string
         (loop for block across blocks
               when (eq :text (content-block-type block))
                 collect (content-block-text block))))

(defun %failure-detail (result)
  "Render RESULT's failed stop reason with optional provider-authored detail."
  (let ((reason (%stop-reason-text (subagent-result-stop-reason result))))
    (if (subagent-result-diagnostic-p result)
        (format nil "~a; diagnostic: ~a" reason (subagent-result-diagnostic result))
        reason)))

(defun %run-outcome (result)
  "Map RESULT to the task outcome.

Completed carries final text, local cancellation (`aborted' without a diagnostic)
is killed, and provider-diagnosed remote aborts plus every other reason are
failed without partial output."
  (case (subagent-result-stop-reason result)
    (:completed (list :status :completed :output (%final-text (subagent-result-output result))))
    (:aborted (if (subagent-result-diagnostic-p result)
                  (list :status :failed :detail (%failure-detail result))
                  (list :status :killed)))
    (t (list :status :failed :detail (%failure-detail result)))))

(defun settle-run (run)
  "Await RUN's result, dispose it, then answer its task outcome.

Result and disposal failures become `:FAILED'; when both fail, both details
survive.  Answers the JobOutcome plist for the `jobs' registration."
  (multiple-value-bind (value error settled) (job-completion-await (subagent-run-result run))
    (declare (ignore settled))
    (let ((outcome (if error
                       (list :status :failed :detail (princ-to-string error))
                       (%run-outcome value))))
      (let ((disposal
              (handler-case (progn (funcall (subagent-run-dispose run)) nil)
                (error (condition) condition))))
        (if disposal
            (let ((prefix (if (getf outcome :detail)
                              (format nil "~a; " (getf outcome :detail))
                              "")))
              (list :status :failed
                    :detail (format nil "~adispose failed: ~a" prefix disposal)))
            outcome)))))
