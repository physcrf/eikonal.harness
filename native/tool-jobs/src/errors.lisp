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
;;;;     `apply' throws the other two, but the native service's activation channel
;;;;     reports a refused configuration as an issue list — the shape the Cordis
;;;;     configuration validator and the bridge share — rather than by throwing a
;;;;     module class.  RESOLVE-TOOL-JOBS-CONFIG therefore answers
;;;;     `(VALUES NIL ISSUES)' for both cross-field refusals, so a deployment sees
;;;;     one refusal channel and one wording, and no class exists with a throw site
;;;;     that the service path never reaches.

(in-package #:eikonal.harness.native.tool-jobs)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-harness-error tool-jobs-error (harness.error)
    (:code "TOOL_JOBS_ERROR"
     :documentation
     "Base for every refusal the model-facing job tools reach a caller with.

CODE, inherited from HARNESS.ERROR, is the stable machine-readable tag.  MESSAGE
defaults to NIL so a class that names the refusal through its code alone reports
the code; the throw site always supplies one."))

(defun tool-jobs-error-code (condition)
  "CONDITION's stable machine-readable code.

The slot and its reader are HARNESS.ERROR's; this is the exported spelling this
module and its consumers use."
  (harness.error.code condition))

;;; ---------------------------------------------------------------------------
;;; An id that cannot name a job
;;; ---------------------------------------------------------------------------

(define-harness-error invalid-job-id-error (tool-jobs-error)
    (:code "TOOL_JOBS_INVALID_JOB_ID"
     :documentation
     "The model passed an empty `job_id', which no registry ever issues."))
