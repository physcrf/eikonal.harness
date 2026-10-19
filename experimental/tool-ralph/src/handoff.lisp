;;;; handoff.lisp --- the Ralph loop's round report and configuration
;;;;
;;;; Port of the decisions in `packages/experimental/tool-ralph/src/index.ts': the
;;;; deployment policy, the structured round report's validation rules, and one round's
;;;; outcome.  The loop itself is a workflow script upstream; these are the rules it
;;;; applies, stated where they can be tested without running a child agent.
;;;;
;;;; Differences from the original:
;;;;   The decisions are functions
;;;;     The original embeds its checks in the workflow script (`validateReport',
;;;;     `normalizedText', the status switch).  Here they are ordinary functions over a
;;;;     report plist, so the same rules run in any workflow engine.
;;;;   A report is a keyword plist
;;;;     `(:status :continue|:complete|:blocked :summary … :evidence (…) :next-steps (…)
;;;;     :blocker …)'; the JSON schema upstream's child must answer maps one-to-one.

(in-package #:eikonal.harness.experimental.tool-ralph)

;;; ---------------------------------------------------------------------------
;;; The deployment policy
;;; ---------------------------------------------------------------------------

(defun resolve-ralph-config (config)
  "CONFIG resolved to the loop's policy.

Defaults are the shipped ones: `spawn' for the fresh provider, 256 rounds, and 16384
characters for both the handoff and the parent-facing result."
  (let ((provider (or (getf config :subagent-provider) "spawn"))
        (max-rounds (or (getf config :max-rounds) 256))
        (max-handoff (or (getf config :max-handoff-chars) 16384))
        (max-result (or (getf config :max-result-chars) 16384)))
    (unless (and (stringp provider) (plusp (length provider)))
      (error "tool-ralph: subagentProvider must be a non-empty provider name"))
    (dolist (pair (list (cons "maxRounds" max-rounds)
                        (cons "maxHandoffChars" max-handoff)
                        (cons "maxResultChars" max-result)))
      (unless (and (integerp (cdr pair)) (plusp (cdr pair)))
        (error "tool-ralph: ~a must be a positive integer" (car pair))))
    (list :subagent-provider provider
          :max-rounds max-rounds
          :max-handoff-chars max-handoff
          :max-result-chars max-result)))

;;; ---------------------------------------------------------------------------
;;; One round's report
;;; ---------------------------------------------------------------------------

(defun normalized-text-p (value)
  "Whether VALUE is a non-empty string with no surrounding whitespace."
  (and (stringp value)
       (plusp (length value))
       (equal value (string-trim '(#\Space #\Tab #\Newline #\Return) value))))

(defun normalized-list-p (value)
  "Whether VALUE is a list of normalized strings (possibly empty)."
  (and (listp value) (every #'normalized-text-p value)))

(defun validated-round-report (report max-handoff-chars)
  "REPORT validated as one round's structured handoff, answering it.

The status rules are what make the handoff a contract: a continuing round must carry
next steps and no blocker; a complete one must carry evidence and neither next steps
nor a blocker; a blocked one must name a concrete blocker.  The serialized size is
bounded, because the handoff is what the next fresh child reads."
  (unless (and (consp report) (keywordp (first report)))
    (error "Ralph child returned no structured round report"))
  (unless (normalized-text-p (getf report :summary))
    (error "Ralph round report summary must be non-empty and normalized"))
  (unless (and (normalized-list-p (getf report :evidence))
               (normalized-list-p (getf report :next-steps)))
    (error "Ralph round report evidence and nextSteps must contain only non-empty normalized strings"))
  (let ((blocker (getf report :blocker)))
    (unless (and (stringp blocker)
                 (equal blocker (string-trim '(#\Space #\Tab #\Newline #\Return) blocker)))
      (error "Ralph round report blocker must be a normalized string"))
    (case (getf report :status)
      (:continue
       (when (or (null (getf report :next-steps))
                 (plusp (length blocker)))
         (error "a continuing Ralph report needs nextSteps and an empty blocker")))
      (:complete
       (when (or (null (getf report :evidence))
                 (getf report :next-steps)
                 (plusp (length blocker)))
         (error "a complete Ralph report needs evidence, no nextSteps, and an empty blocker")))
      (:blocked
       (unless (normalized-text-p blocker)
         (error "a blocked Ralph report needs a concrete blocker")))
      (t (error "Ralph round report status is invalid"))))
  ;; The serialized handoff the next child reads is what the bound applies to.
  (let ((size (length (format nil "~s" report))))
    (when (> size max-handoff-chars)
      (error "Ralph round report exceeds maxHandoffChars (~a > ~a)" size max-handoff-chars)))
  report)

(defun round-outcome (report round max-rounds)
  "The run outcome a round's REPORT names.

A terminating report ends the run at that round; a continuing one is budget-limited
when it was the last round allowed."
  (case (getf report :status)
    (:complete (list :status :complete :rounds-started round :report report))
    (:blocked (list :status :blocked :rounds-started round :report report))
    (:continue (if (>= round max-rounds)
                   (list :status :budget-limited :rounds-started max-rounds :report report)
                   (list :status :continue :rounds-started round :report report)))
    (t (error "Ralph round report status is invalid"))))

(defun round-failed-outcome (round &optional last-report)
  "The outcome of a round whose child answered nothing."
  (append (list :status :round-failed :rounds-started round)
          (when last-report (list :last-report last-report))))
