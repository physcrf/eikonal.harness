;;;; errors.lisp --- the refusals the model-facing job tools author
;;;;
;;;; Port of the `throw new Error(…)' sites in `jobs/tool-jobs/src/index.ts'.
;;;; Upstream throws two: `validateJobId' refuses an empty id, and `apply'
;;;; refuses a deployment whose wait default exceeds its cap or whose wake budget
;;;; is not a whole number of turns.
;;;;
;;;; Differences from the original:
;;;;
;;;;   One class per runtime refusal, on the harness base
;;;;     `validateJobId' throws a bare `Error', so the class is new information
;;;;     rather than a ported shape, on the same harness base the rest of the
;;;;     port's domains use.
;;;;   The two configuration refusals are issues, not conditions
;;;;     `apply' throws the other two, but a plugin's configuration channel here
;;;;     is its Cordis validator, which reports a refused load as an issue list
;;;;     rather than by throwing.  RESOLVE-TOOL-JOBS-CONFIG therefore answers
;;;;     `(VALUES NIL ISSUES)' for both cross-field refusals, so a deployment sees
;;;;     one refusal channel and one wording, and no class exists with a throw site
;;;;     that the plugin path never reaches.

(in-package #:eikonal.harness.jobs.tool-jobs)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-jobs-error (harness-error)
  ()
  (:default-initargs :code "TOOL_JOBS_ERROR" :message nil)
  (:documentation
   "Base for every refusal the model-facing job tools reach a caller with.

CODE, inherited from HARNESS-ERROR, is the stable machine-readable tag.  MESSAGE
defaults to NIL so a class that names the refusal through its code alone reports
the code; the throw site always supplies one.")
  (:report (lambda (condition stream)
             (let ((message (harness-error-message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness-error-code condition) stream))))))

(defun tool-jobs-error-code (condition)
  "CONDITION's stable machine-readable code.

The slot and its reader are HARNESS-ERROR's; this is the exported spelling this
module and its consumers use."
  (harness-error-code condition))

;;; ---------------------------------------------------------------------------
;;; An id that cannot name a job
;;; ---------------------------------------------------------------------------

(define-condition invalid-job-id-error (tool-jobs-error)
  ()
  (:default-initargs :code "TOOL_JOBS_INVALID_JOB_ID")
  (:documentation
   "The model passed an empty `job_id', which no registry ever issues."))