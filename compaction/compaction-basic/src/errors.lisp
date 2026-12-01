;;;; errors.lisp --- the refusals the basic compaction backend authors itself
;;;;
;;;; Port of the refusal sites of `config.ts', `region.ts', `summarizer.ts', and
;;;; `index.ts'.  Every one of the original's throws carries no type or one type
;;;; of its own: `TargetPressureConfigError' is a declared class, `SurfaceChangedError'
;;;; is a local class, and the rest are bare `Error's rendered from interpolated
;;;; text.  Each refusal therefore gets a class here on one base, with a stable
;;;; `code' and a report that reproduces the original's wording exactly, because
;;;; that text is what a caller matches with `search' and what a surface renders.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("...")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  COMPACTION-BASIC-ERROR-CODE is
;;;;     the programmatic tag on the pattern the compaction seam and EIKONAL.HARNESS.CORE.SESSION
;;;;     already set; no caller parses a report.
;;;;   Fields are slots, and every report is derived
;;;;     The original interpolates the offending name, key, or number at the
;;;;     throw site.  It is a slot here and the report is computed from it, so a
;;;;     report cannot disagree with its own data.
;;;;   TARGET-PRESSURE-CONFIG-ERROR keeps the two fields it declares
;;;;     Upstream it carries `targetKey' and `message' because a warning is
;;;;     suppressed per target and the message is the actionable detail.  Those
;;;;     stay two slots with two readers.
;;;;   A code is a keyword where the original used a string
;;;;     `error.code = "MAX_TOKENS"' is `:MAX-TOKENS' here, the reading the
;;;;     compaction seam's own closed vocabularies take.
;;;;
;;;; `summarizeWithLlm' turns a provider finish failure into the typed LLM error
;;;; and a visual summary into an UNSUPPORTED_CONTENT one; both go through
;;;; EIKONAL.HARNESS.LLM.LLM's MAKE-LLM-ERROR, which is upstream's `new LlmError(...)'.

(in-package #:eikonal.harness.compaction.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition compaction-basic-error (error)
  ((code :initarg :code :reader compaction-basic-error-code))
  (:documentation
   "Base for every refusal the basic compaction backend authors itself.

CODE is the stable machine-readable tag — `:UNKNOWN-KEY', `:REVERSED-RANGE',
`:SUMMARY-NOT-SMALLER', and the rest — and is what a caller routes on.  Every
subclass that states its own report prints the wording the original threw.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (compaction-basic-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Load-time configuration (config.ts)
;;; ---------------------------------------------------------------------------

(define-condition config-unknown-key-error (compaction-basic-error)
  ((name :initarg :name :reader config-unknown-key-error-name)
   (key :initarg :key :reader config-unknown-key-error-key))
  (:default-initargs :code :unknown-key)
  (:documentation
   "A configuration record stated a key its scope does not define, before any
default could hide it.  NAME is the scope and KEY the offending key.")
  (:report (lambda (condition stream)
             (format stream "~a: unknown key \"~a\""
                     (config-unknown-key-error-name condition)
                     (config-unknown-key-error-key condition)))))

(define-condition config-auto-type-error (compaction-basic-error)
  ((name :initarg :name :reader config-auto-type-error-name))
  (:default-initargs :code :auto-not-boolean)
  (:documentation
   "The `auto' switch was present and not a boolean.  NAME is the scope.")
  (:report (lambda (condition stream)
             (format stream "~a: auto must be a boolean"
                     (config-auto-type-error-name condition)))))

(define-condition config-retention-ratio-error (compaction-basic-error)
  ((name :initarg :name :reader config-retention-ratio-error-name)
   (retain-ratio :initarg :retain-ratio
                 :reader config-retention-ratio-error-retain-ratio)
   (threshold-ratio :initarg :threshold-ratio
                    :reader config-retention-ratio-error-threshold-ratio))
  (:default-initargs :code :retention-ratio-not-below-threshold)
  (:documentation
   "A resolved retention ratio was at or above the resolved pressure threshold.
NAME is the scope the check ran under.")
  (:report (lambda (condition stream)
             (format stream "~a: retainRatio (~a) must be less than the resolved thresholdRatio (~a)"
                     (config-retention-ratio-error-name condition)
                     (config-retention-ratio-error-retain-ratio condition)
                     (config-retention-ratio-error-threshold-ratio condition)))))

(define-condition config-model-policies-type-error (compaction-basic-error)
  ()
  (:default-initargs :code :model-policies-not-array)
  (:documentation
   "The `modelPolicies' member was present and not an array.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "BasicCompactionConfig: modelPolicies must be an array" stream))))

(define-condition config-duplicate-model-policy-error (compaction-basic-error)
  ((provider :initarg :provider :reader config-duplicate-model-policy-error-provider)
   (model :initarg :model :reader config-duplicate-model-policy-error-model))
  (:default-initargs :code :duplicate-model-policy)
  (:documentation
   "Two exact-target overrides named the same provider/model route, so which one
would win is undefined.")
  (:report (lambda (condition stream)
             (format stream "BasicCompactionConfig: duplicate model policy for ~a/~a"
                     (config-duplicate-model-policy-error-provider condition)
                     (config-duplicate-model-policy-error-model condition)))))

(define-condition config-model-policy-shape-error (compaction-basic-error)
  ((name :initarg :name :reader config-model-policy-shape-error-name))
  (:default-initargs :code :model-policy-not-object)
  (:documentation
   "One exact-target override was not a record.  NAME is its indexed scope.")
  (:report (lambda (condition stream)
             (format stream "~a must be an object"
                     (config-model-policy-shape-error-name condition)))))

(define-condition config-provider-error (compaction-basic-error)
  ((name :initarg :name :reader config-provider-error-name))
  (:default-initargs :code :provider-not-non-empty-string)
  (:documentation
   "An exact-target override's `provider' was not a non-empty string.")
  (:report (lambda (condition stream)
             (format stream "~a.provider must be a non-empty string"
                     (config-provider-error-name condition)))))

(define-condition config-model-error (compaction-basic-error)
  ((name :initarg :name :reader config-model-error-name))
  (:default-initargs :code :model-not-non-empty-string)
  (:documentation
   "An exact-target override's `model' was not a non-empty string.")
  (:report (lambda (condition stream)
             (format stream "~a.model must be a non-empty string"
                     (config-model-error-name condition)))))

(define-condition config-retention-exclusive-error (compaction-basic-error)
  ((name :initarg :name :reader config-retention-exclusive-error-name))
  (:default-initargs :code :retention-mutually-exclusive)
  (:documentation
   "A scope stated both retention forms, which are mutually exclusive.")
  (:report (lambda (condition stream)
             (format stream "~a: retainRatio and retainTokens are mutually exclusive"
                     (config-retention-exclusive-error-name condition)))))

(define-condition config-ratio-error (compaction-basic-error)
  ((name :initarg :name :reader config-ratio-error-name)
   (value :initarg :value :reader config-ratio-error-value))
  (:default-initargs :code :ratio-out-of-range)
  (:documentation
   "A ratio was not a finite number in the interval (0, 1].")
  (:report (lambda (condition stream)
             (format stream "~a (~a) must be a number in (0, 1]"
                     (config-ratio-error-name condition)
                     (config-ratio-error-value condition)))))

(define-condition config-non-negative-integer-error (compaction-basic-error)
  ((name :initarg :name :reader config-non-negative-integer-error-name)
   (value :initarg :value :reader config-non-negative-integer-error-value))
  (:default-initargs :code :not-non-negative-integer)
  (:documentation
   "A count was not a non-negative integer.")
  (:report (lambda (condition stream)
             (format stream "~a (~a) must be a non-negative integer"
                     (config-non-negative-integer-error-name condition)
                     (config-non-negative-integer-error-value condition)))))

(define-condition config-positive-integer-error (compaction-basic-error)
  ((name :initarg :name :reader config-positive-integer-error-name)
   (value :initarg :value :reader config-positive-integer-error-value))
  (:default-initargs :code :not-positive-integer)
  (:documentation
   "A count was not a positive integer.")
  (:report (lambda (condition stream)
             (format stream "~a (~a) must be a positive integer"
                     (config-positive-integer-error-name condition)
                     (config-positive-integer-error-value condition)))))

(define-condition config-summarization-provider-type-error (compaction-basic-error)
  ((name :initarg :name :reader config-summarization-provider-type-error-name))
  (:default-initargs :code :summarization-provider-not-string)
  (:documentation
   "The `summarizationProvider' member was present and not a string.")
  (:report (lambda (condition stream)
             (format stream "~a.summarizationProvider must be a string"
                     (config-summarization-provider-type-error-name condition)))))

(define-condition config-summarization-model-type-error (compaction-basic-error)
  ((name :initarg :name :reader config-summarization-model-type-error-name))
  (:default-initargs :code :summarization-model-not-string)
  (:documentation
   "The `summarizationModel' member was present and not a string.")
  (:report (lambda (condition stream)
             (format stream "~a.summarizationModel must be a string"
                     (config-summarization-model-type-error-name condition)))))

(define-condition config-summarization-pair-error (compaction-basic-error)
  ((name :initarg :name :reader config-summarization-pair-error-name))
  (:default-initargs :code :summarization-pair)
  (:documentation
   "A scope cleared or replaced only half of the summarization target, which must
be set together as an empty or non-empty pair.")
  (:report (lambda (condition stream)
             (format stream "~a: summarizationProvider and summarizationModel must be set together as an empty or non-empty pair"
                     (config-summarization-pair-error-name condition)))))

(define-condition target-pressure-config-error (compaction-basic-error)
  ((target-key :initarg :target-key :reader target-pressure-config-error-target-key)
   (message :initarg :message :reader target-pressure-config-error-message))
  (:default-initargs :code :target-pressure-config)
  (:documentation
   "One routed model's pressure configuration is unusable.

TARGET-KEY is the exact provider/model route used as the warning-suppression key
and MESSAGE the actionable failure detail.  Not a MANUAL-COMPACTION-ERROR:
upstream this is a declared class of its own, kept apart so a step-boundary
listener can warn once per target instead of failing the turn.")
  (:report (lambda (condition stream)
             (format stream "~a" (target-pressure-config-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; The region transaction (region.ts)
;;; ---------------------------------------------------------------------------

(define-condition region-surface-mismatch-error (compaction-basic-error)
  ()
  (:default-initargs :code :surface-mismatch)
  (:documentation
   "The priced measurement's nodes did not match the session's current surface.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "compaction: token-meter surface does not match the current session surface"
                           stream))))

(define-condition region-no-open-turn-error (compaction-basic-error)
  ()
  (:default-initargs :code :no-open-turn)
  (:documentation
   "A `current-turn'-owned compaction found no open turn to enclose its events.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "compactRegion: no open turn — automatic compaction events must be enclosed in a turn"
                           stream))))

(define-condition region-surface-changed-error (compaction-basic-error)
  ((message :initarg :message :reader region-surface-changed-error-message))
  (:default-initargs :code :surface-changed)
  (:documentation
   "A summary's replacement boundaries were no longer the ones it was built from.

Distinguished from summarizer and shrink failures so a manual caller can report
the two causes differently.  MESSAGE is the exact text the original threw.")
  (:report (lambda (condition stream)
             (format stream "~a" (region-surface-changed-error-message condition)))))

(define-condition region-start-not-found-error (compaction-basic-error)
  ((start :initarg :start :reader region-start-not-found-error-start))
  (:default-initargs :code :start-not-found)
  (:documentation "A requested start seq was not a current surface node.")
  (:report (lambda (condition stream)
             (format stream "compactRegion: start seq ~a not found in surface"
                     (region-start-not-found-error-start condition)))))

(define-condition region-end-not-found-error (compaction-basic-error)
  ((end :initarg :end :reader region-end-not-found-error-end))
  (:default-initargs :code :end-not-found)
  (:documentation "A requested end seq was not a current surface node.")
  (:report (lambda (condition stream)
             (format stream "compactRegion: end seq ~a not found in surface"
                     (region-end-not-found-error-end condition)))))

(define-condition region-reversed-range-error (compaction-basic-error)
  ((start :initarg :start :reader region-reversed-range-error-start)
   (start-index :initarg :start-index :reader region-reversed-range-error-start-index)
   (end :initarg :end :reader region-reversed-range-error-end)
   (end-index :initarg :end-index :reader region-reversed-range-error-end-index))
  (:default-initargs :code :reversed-range)
  (:documentation
   "A requested start position came after its end position on the surface.")
  (:report (lambda (condition stream)
             (format stream "compactRegion: start seq ~a (position ~a) is after end seq ~a (position ~a) on the surface"
                     (region-reversed-range-error-start condition)
                     (region-reversed-range-error-start-index condition)
                     (region-reversed-range-error-end condition)
                     (region-reversed-range-error-end-index condition)))))

(define-condition region-unbalanced-start-error (compaction-basic-error)
  ((start :initarg :start :reader region-unbalanced-start-error-start))
  (:default-initargs :code :unbalanced-start)
  (:documentation
   "A requested start boundary would split a step's tool-call/result pair.")
  (:report (lambda (condition stream)
             (format stream "compactRegion: start seq ~a is not a balanced boundary (would split a step's tool-call/result pair)"
                     (region-unbalanced-start-error-start condition)))))

(define-condition region-unbalanced-end-error (compaction-basic-error)
  ((end :initarg :end :reader region-unbalanced-end-error-end))
  (:default-initargs :code :unbalanced-end)
  (:documentation
   "A requested end boundary would split a step, or the step is still open.")
  (:report (lambda (condition stream)
             (format stream "compactRegion: end seq ~a is not a balanced boundary (would split a step, or the step is still open)"
                     (region-unbalanced-end-error-end condition)))))

(define-condition region-summary-not-smaller-error (compaction-basic-error)
  ((framed-tokens :initarg :framed-tokens
                  :reader region-summary-not-smaller-error-framed-tokens)
   (shadowed-tokens :initarg :shadowed-tokens
                    :reader region-summary-not-smaller-error-shadowed-tokens))
  (:default-initargs :code :summary-not-smaller)
  (:documentation
   "The framed replacement checkpoint was not cheaper than the span it would
shadow, so the replacement would not lower the next request's pressure.")
  (:report (lambda (condition stream)
             (format stream "summary is not smaller than the shadowed content (~a estimated framed tokens >= ~a)"
                     (region-summary-not-smaller-error-framed-tokens condition)
                     (region-summary-not-smaller-error-shadowed-tokens condition)))))

(define-condition region-no-result-error (compaction-basic-error)
  ()
  (:default-initargs :code :no-result)
  (:documentation
   "Every path without a result records and throws a failure, so this guard is
unreachable; it is ported for completeness.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "compaction committed without a result" stream))))

;;; ---------------------------------------------------------------------------
;;; The backend policy (index.ts)
;;; ---------------------------------------------------------------------------

(define-condition compaction-above-threshold-error (compaction-basic-error)
  ((attempts :initarg :attempts :reader compaction-above-threshold-error-attempts)
   (total-tokens :initarg :total-tokens
                 :reader compaction-above-threshold-error-total-tokens)
   (threshold-tokens :initarg :threshold-tokens
                     :reader compaction-above-threshold-error-threshold-tokens))
  (:default-initargs :code :above-threshold)
  (:documentation
   "Retention was exhausted while pressure stayed above the threshold.")
  (:report (lambda (condition stream)
             (format stream "compaction still above threshold after ~a compaction attempts (~a estimated tokens >= threshold ~a)"
                     (compaction-above-threshold-error-attempts condition)
                     (compaction-above-threshold-error-total-tokens condition)
                     (compaction-above-threshold-error-threshold-tokens condition)))))

;;; ---------------------------------------------------------------------------
;;; The default summarizer (summarizer.ts)
;;; ---------------------------------------------------------------------------

(define-condition no-summarization-target-error (compaction-basic-error)
  ()
  (:default-initargs :code :no-summarization-target)
  (:documentation
   "No complete provider/model target could be resolved for summarization.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "no provider/model available for summarization: set both BasicCompactionConfig summarization fields, route one request, or set both AgentOptions fields"
                           stream))))

(define-condition summarization-truncated-error (compaction-basic-error)
  ()
  (:default-initargs :code :max-tokens)
  (:documentation
   "A summarization call hit the output token cap, so its checkpoint is
incomplete.  The original's `error.code' is the string \"MAX_TOKENS\"; the tag
here is the keyword `:MAX-TOKENS'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "summarization truncated at the token cap (incomplete checkpoint)"
                           stream))))

(define-condition summarization-empty-error (compaction-basic-error)
  ()
  (:default-initargs :code :empty-summary)
  (:documentation
   "A summarization call succeeded with no non-blank text, so there is no
checkpoint to land.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "summarization produced no text summary content" stream))))

;;; ---------------------------------------------------------------------------
;;; The substituted meter seam (meter.lisp)
;;; ---------------------------------------------------------------------------

(define-condition missing-token-meter-error (compaction-basic-error)
  ()
  (:default-initargs :code :missing-token-meter)
  (:documentation
   "The backend was asked to price a history with no token meter available.

`@deepseek-ai/dsh-token-meter' is not ported in this checkout, so the meter is an
explicit contributing service; a composition that mounts the backend without one
reaches this.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "compaction-basic: no `token-meter' service is available to price the conversation"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The recoverable summarization failure
;;; ---------------------------------------------------------------------------
;;; A provider failure during summarization is signalled, not thrown, so a handler
;;; can invoke the RETRY-COMPACTION restart before the original error propagates.
;;; The default handler retries once; SKIP-COMPACTION is the other exit.

(define-condition compaction-failed (condition)
  ((cause :initarg :cause :reader compaction-failed-cause))
  (:documentation
   "One summarization attempt failed; RETRY-COMPACTION and SKIP-COMPACTION are
available from inside the handler.

This is signalled from the dynamic extent of COMPACTION-ENGINE-SUMMARIZE's
restart-case.  An unhandled signal returns and the original CAUSE is re-signalled,
which is the pre-recovery behavior.")
  (:report (lambda (condition stream)
             (format stream "compaction attempt failed: ~a"
                     (compaction-failed-cause condition)))))
