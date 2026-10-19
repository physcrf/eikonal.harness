;;;; policy.lisp --- the fixed Ralph loop's data contract
;;;;
;;;; Port of the deployment-owned half of
;;;; `packages/experimental/tool-ralph/src/index.ts': the report schema, the
;;;; configuration resolution, the normalized-string rules for one round report,
;;;; the defensive re-read across the provider boundary, the terminal result, and
;;;; the round prompt builder.  The model supplies data only; it cannot alter the
;;;; loop, provider route, schema, or handoff validation.
;;;;
;;;; Differences from the original:
;;;;   The report is a string-keyed plist
;;;;     `RalphRoundReport''s members are wire names; the plist keeps them, and the
;;;;     `blocker,evidence,nextSteps,status,summary' key-set check reads its keys.
;;;;   `JSON.stringify(report).length' is this port's writer
;;;;     The handoff ceiling counts the characters `JSON-STRINGIFY' produces, which
;;;;     is the same compact form.
;;;;   The workflow script is not ported
;;;;     The fixed script's orchestration needs the workflow engine; only the data
;;;;     contract it enforces is here.  See log.md.

(in-package #:eikonal.harness.experimental.tool-ralph)

(defparameter +default-subagent-provider+ "spawn"
  "Fresh structured-output provider used for every round.")

(defparameter +default-max-rounds+ 256
  "Default and deployment ceiling for one call's round count.")

(defparameter +default-max-handoff-chars+ 16384
  "Maximum serialized characters in one structured handoff.")

(defparameter +default-max-result-chars+ 16384
  "Maximum characters in a successful parent-facing terminal text.")

(defparameter +ralph-call-description+
  "Run a foreground fresh-agent Ralph loop toward one immutable objective. Use only when the direct human explicitly asks for Ralph or fresh-agent iteration. Each round opens a new child with no parent conversation or prior child session; the shared workspace is long-term memory, and only a bounded structured report crosses rounds. The call returns when a worker reports completion or a concrete blocker, or at the round limit. Ordinary long-running same-session work belongs to goal tools."
  "The model-facing tool description.")

(defparameter +ralph-meta+
  (list "name" "ralph-loop"
        "description" "Iterate toward one objective with a fresh child and bounded structured handoff per round."
        "phases" (vector (list "title" "Fresh-agent rounds"
                               "detail" "One clean child context per Ralph round.")))
  "The workflow identity the fixed script runs under.")

(defun ralph-report-schema ()
  "The structured round report's schema, as JSON Schema."
  (list "type" "object"
        "properties" (list "status" (list "type" "string"
                                          "enum" (vector "continue" "complete" "blocked"))
                           "summary" (list "type" "string")
                           "evidence" (list "type" "array"
                                            "items" (list "type" "string"))
                           "nextSteps" (list "type" "array"
                                             "items" (list "type" "string"))
                           "blocker" (list "type" "string"))
        "required" (vector "status" "summary" "evidence" "nextSteps" "blocker")
        "additionalProperties" nil))

(defstruct (ralph-config
            (:constructor make-ralph-config
                (&key (subagent-provider +default-subagent-provider+)
                      (max-rounds +default-max-rounds+)
                      (max-handoff-chars +default-max-handoff-chars+)
                      (max-result-chars +default-max-result-chars+))))
  "The deployment policy the fixed workflow runs under."
  (subagent-provider +default-subagent-provider+ :read-only t)
  (max-rounds +default-max-rounds+ :read-only t)
  (max-handoff-chars +default-max-handoff-chars+ :read-only t)
  (max-result-chars +default-max-result-chars+ :read-only t))

(defun %positive-safe-integer-p (value)
  (and (integerp value) (plusp value) (<= value 9007199254740991)))

(defun %normalized-string-p (value)
  (and (stringp value)
       (plusp (length value))
       (equal value (string-trim '(#\Space #\Tab #\Newline #\Return) value))))

(defun resolve-ralph-config (config)
  "Validate CONFIG even when a caller invokes the plugin without Loader normalization."
  (let ((provider (or (getf config :subagent-provider) +default-subagent-provider+))
        (max-rounds (or (getf config :max-rounds) +default-max-rounds+))
        (max-handoff (or (getf config :max-handoff-chars) +default-max-handoff-chars+))
        (max-result (or (getf config :max-result-chars) +default-max-result-chars+)))
    (unless (and (%normalized-string-p provider))
      (error "subagentProvider must be a non-empty normalized string"))
    (unless (%positive-safe-integer-p max-rounds)
      (error "maxRounds must be a positive safe integer"))
    (unless (%positive-safe-integer-p max-handoff)
      (error "maxHandoffChars must be a positive safe integer"))
    (unless (%positive-safe-integer-p max-result)
      (error "maxResultChars must be a positive safe integer"))
    (make-ralph-config :subagent-provider provider :max-rounds max-rounds
                       :max-handoff-chars max-handoff :max-result-chars max-result)))

(defun resolve-max-rounds (requested ceiling)
  "Resolve one model-selected cap against the deployment CEILING."
  (let ((value (or requested ceiling)))
    (unless (%positive-safe-integer-p value)
      (error "Ralph maxRounds must be a positive safe integer"))
    (when (> value ceiling)
      (error "Ralph maxRounds ~a exceeds the deployment ceiling ~a" value ceiling))
    value))

(defun normalized-text-p (value)
  "Whether VALUE is a non-empty string with no leading or trailing whitespace."
  (%normalized-string-p value))

(defun normalized-list-p (value)
  "Whether VALUE is an array of NORMALIZED-TEXT-P members."
  (and (vectorp value) (not (stringp value))
       (loop for member across value always (%normalized-string-p member))))

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun validate-report (report max-handoff-chars)
  "Validate one round REPORT and answer it, or signal the script's own refusal.

REPORT is a string-keyed plist; MAX-HANDOFF-CHARS bounds its serialized length."
  (unless (json-object-p report)
    (error "Ralph child returned no structured round report"))
  (unless (%normalized-string-p (%field report "summary"))
    (error "Ralph round report summary must be non-empty and normalized"))
  (unless (and (normalized-list-p (%field report "evidence"))
               (normalized-list-p (%field report "nextSteps")))
    (error "Ralph round report evidence and nextSteps must contain only non-empty normalized strings"))
  (let ((blocker (%field report "blocker")))
    (unless (stringp blocker)
      (error "Ralph round report blocker must be a normalized string")))
  (destructuring-bind (&key status) (list :status (%field report "status"))
    (let ((blocker (nth-value 0 (json-object-field report "blocker")))
          (evidence (nth-value 0 (json-object-field report "evidence")))
          (next-steps (nth-value 0 (json-object-field report "nextSteps"))))
      (cond
        ((equal status "continue")
         (when (or (zerop (length evidence)) nil) nil)
         (when (or (zerop (length next-steps)) (not (equal blocker "")))
           (error "a continuing Ralph report needs nextSteps and an empty blocker")))
        ((equal status "complete")
         (when (or (zerop (length evidence)) (plusp (length next-steps)) (not (equal blocker "")))
           (error "a complete Ralph report needs evidence, no nextSteps, and an empty blocker")))
        ((equal status "blocked")
         (unless (%normalized-string-p blocker)
           (error "a blocked Ralph report needs a concrete blocker")))
        (t (error "Ralph round report status is invalid")))))
  (let ((serialized (json-stringify report)))
    (when (> (length serialized) max-handoff-chars)
      (error "Ralph round report exceeds maxHandoffChars (~a > ~a)"
             (length serialized) max-handoff-chars)))
  report)

(defun %key-set (object)
  "OBJECT's member names, sorted, joined by a comma."
  (format nil "~{~a~^,~}"
          (sort (loop for (key nil) on object by #'cddr collect key) #'string<)))

(defun read-report (value expected-status max-chars)
  "Defensively decode the fixed script's report across a provider boundary."
  (unless (and (json-object-p value)
               (equal (%key-set value) "blocker,evidence,nextSteps,status,summary")
               (equal (%field value "status") expected-status)
               (%normalized-string-p (%field value "summary"))
               (normalized-list-p (%field value "evidence"))
               (normalized-list-p (%field value "nextSteps"))
               (stringp (%field value "blocker"))
               (equal (%field value "blocker")
                      (string-trim '(#\Space #\Tab #\Newline #\Return) (%field value "blocker"))))
    (error "Ralph workflow returned a malformed round report"))
  (let ((report (list "status" expected-status
                      "summary" (%field value "summary")
                      "evidence" (%field value "evidence")
                      "nextSteps" (%field value "nextSteps")
                      "blocker" (%field value "blocker"))))
    (let ((blocker (%field report "blocker"))
          (evidence (%field report "evidence"))
          (next-steps (%field report "nextSteps")))
      (cond
        ((and (equal expected-status "continue")
              (or (zerop (length next-steps)) (not (equal blocker ""))))
         (error "Ralph workflow returned an invalid continuing report"))
        ((and (equal expected-status "complete")
              (or (zerop (length evidence)) (plusp (length next-steps)) (not (equal blocker ""))))
         (error "Ralph workflow returned an invalid completion report"))
        ((and (equal expected-status "blocked") (not (%normalized-string-p blocker)))
         (error "Ralph workflow returned an invalid blocked report"))))
    (let ((chars (length (json-stringify report))))
      (when (> chars max-chars)
        (error "Ralph workflow returned an oversized handoff (~a > ~a)" chars max-chars)))
    report))

(defun read-run-result (value max-rounds max-handoff-chars)
  "Defensively decode the fixed script's terminal value.

Answers `(:STATUS … :ROUNDS-STARTED … [:REPORT …] [:LAST-REPORT …])'."
  (unless (and (json-object-p value)
               (integerp (%field value "roundsStarted"))
               (<= 1 (%field value "roundsStarted") max-rounds))
    (error "Ralph workflow returned a malformed terminal result"))
  (let ((rounds (%field value "roundsStarted"))
        (status (%field value "status"))
        (keys (%key-set value)))
    (labels ((terminal (expected-status expected-keys &key (report-key "report"))
               (unless (equal keys expected-keys)
                 (error "Ralph workflow returned a malformed terminal result"))
               (list :status expected-status :rounds-started rounds
                     :report (read-report (%field value report-key) expected-status max-handoff-chars))))
      (cond
        ((equal status "complete")
         (terminal "complete" "report,roundsStarted,status"))
        ((equal status "blocked")
         (terminal "blocked" "report,roundsStarted,status"))
        ((equal status "budget-limited")
         (unless (equal keys "report,roundsStarted,status")
           (error "Ralph workflow returned a malformed terminal result"))
         (unless (= rounds max-rounds)
           (error "Ralph workflow returned budget-limited before the round limit"))
         (list :status "budget-limited" :rounds-started rounds
               :report (read-report (%field value "report") "continue" max-handoff-chars)))
        ((equal status "round-failed")
         (unless (equal keys "lastReport,roundsStarted,status")
           (error "Ralph workflow returned a malformed terminal result"))
         (if (= rounds 1)
             (progn
               (unless (null (%field value "lastReport"))
                 (error "Ralph workflow returned an invalid first-round failure"))
               (list :status "round-failed" :rounds-started rounds))
             (progn
               (when (null (%field value "lastReport"))
                 (error "Ralph workflow returned a round failure without its last handoff"))
               (list :status "round-failed" :rounds-started rounds
                     :last-report (read-report (%field value "lastReport") "continue"
                                               max-handoff-chars)))))
        (t (error "Ralph workflow returned an unknown terminal status"))))))

(defun round-prompt (objective round max-rounds previous-report)
  "The prompt one fresh worker receives.

PREVIOUS-REPORT is NIL on the first round."
  (let ((prior (if (null previous-report)
                   "(none — this is the first round)"
                   (json-stringify previous-report))))
    (format nil "~{~a~^~%~%~}"
            (list "You are one fresh worker in a foreground Ralph loop. You receive no parent conversation and no prior child session. Do not call the ralph tool: this round already is its worker."
                  (format nil "Immutable objective:~%~a" objective)
                  (format nil "Ralph round: ~a of ~a." round max-rounds)
                  "The shared workspace and its current working tree are the long-term memory and source of truth. Inspect them before acting, preserve existing work, perform concrete in-scope work, and verify what you change. Treat the previous report only as a bounded handoff; confirm it against the workspace."
                  (format nil "Previous structured handoff:~%~a" prior)
                  "Return one report with exact normalized strings. Use status continue with at least one nextSteps entry while useful work remains; complete only with concrete evidence and no nextSteps; blocked only when no meaningful progress is possible without human input or an external-state change. blocker must be empty unless blocked."))))
