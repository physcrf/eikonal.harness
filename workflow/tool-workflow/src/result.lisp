;;;; result.lisp --- the text and status a finished workflow reports
;;;;
;;;; Port of the outcome half of `packages/workflow/tool-workflow/src/index.ts': the parent-facing
;;;; text (meta name, agent count, the return value capped at a character budget) and the status
;;;; mapping a background run hands to the job registry.
;;;;
;;;; Differences from the original:
;;;;   The return value is compact JSON
;;;;     The original pretty-prints with a two-space indent.  This port writes the value with its
;;;;     one JSON writer, which is compact; the contract that matters — the header, the cap, and the
;;;;     explicit truncation footer — is preserved, and a pretty printer would be a second writer
;;;;     for the same escaping rules.
;;;;   An outcome is a plist
;;;;     `(:status :completed|:killed|:failed :detail … [:result TEXT])' is the job vocabulary.

(in-package #:eikonal.harness.workflow.tool-workflow)

(alexandria:define-constant +workflow-stop-reasons+ '(:completed :cancelled :error)
  :test #'equalp
  :documentation "The stop reasons a settled run reports.")

(defun %plural-agents (count)
  "COUNT with the noun agreeing: `1 agent', `0 agents'."
  (if (= count 1)
      (format nil "1 agent")
      (format nil "~a agents" count)))

(defun render-workflow-result (name agents-started value max-chars &optional value-p)
  "The parent-facing text for one completed run.

VALUE-P says whether the script returned a value: a script that returns nothing has no return value
to show, and printing `null' would suggest it returned one.  A rendering longer than MAX-CHARS keeps
a prefix and states exactly how many characters were dropped, so the model can ask for less next
time."
  (let* ((rendered (if value-p (eikonal.harness.util.json:json-stringify value) "null"))
         (clipped (if (> (length rendered) max-chars)
                      (format nil "~a~%… [truncated: ~a more characters]"
                              (subseq rendered 0 max-chars)
                              (- (length rendered) max-chars))
                      rendered)))
    (format nil "workflow \"~a\" completed (~a).~%Return value:~%~a"
            name (%plural-agents agents-started) clipped)))

(defun stop-reason-error (stop-reason error)
  "The failure text a non-completed run reports, or NIL when it completed.

A cancelled run is not a failure, but it still did not produce a result, so the text says so and
quotes the cancellation reason when there is one."
  (case stop-reason
    (:completed nil)
    (:cancelled (if error
                    (format nil "workflow run was cancelled (~a)" error)
                    "workflow run was cancelled"))
    (:error (format nil "workflow run failed: ~a" (or error "unknown error")))
    (t (format nil "workflow run ended abnormally (~(~a~))" stop-reason))))

(defun job-outcome-of (stop-reason agents-started value error max-chars &optional value-p)
  "The job outcome a settled background run maps to.

A cancelled run answers only its status: the registry merges the kill reason it forwarded, and two
competing details would disagree.  A completed run carries the rendered value as the job's result,
so the model's first read after settlement sees the script's answer."
  (case stop-reason
    (:completed (list :status :completed
                      :detail (%plural-agents agents-started)
                      :result (render-workflow-result (or (getf value :name) "workflow")
                                                      agents-started
                                                      (getf value :value)
                                                      max-chars
                                                      value-p)))
    (:cancelled (list :status :killed))
    (:error (list :status :failed :detail (or error "unknown error")))
    (t (list :status :failed
             :detail (format nil "workflow run ended abnormally (~(~a~))" stop-reason)))))
