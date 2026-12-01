;;;; errors.lisp --- the refusals the tool-result pruner authors itself
;;;;
;;;; Port of the refusal sites of `compaction-tool-result-pruner/src'.  Upstream
;;;; writes two bare `Error's in `index.ts' — both guarding a state the budgets
;;;; make impossible — and nothing at all in `config.ts', whose refusals are
;;;; reported through Cordis' configuration channel as issues (see CONFIG.LISP).
;;;; The native service has no configuration channel of its own, so its ACTIVATE
;;;; resolves the budgets directly and a refusal is this module's own condition.
;;;; Three differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the two classes are new
;;;;     information rather than a ported shape.  TOOL-RESULT-PRUNER-ERROR-CODE is
;;;;     the programmatic tag and no caller parses a report.
;;;;   The missing estimator is its own refusal
;;;;     Upstream reads `ctx.tokenMeter.estimateMessage', which cannot be absent
;;;;     once the service is constructed.  This port takes the estimator as an
;;;;     argument (see the index header), so a service built without one refuses
;;;;     at the pricing site rather than reading a service that is not there.
;;;;   A report is derived from the condition's own slot
;;;;     A refusal that names the offending detail keeps it in a slot and computes
;;;;     the report from it: one place a message can be wrong.

(in-package #:eikonal.harness.native.compaction-tool-result-pruner)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-result-pruner-error (error)
  ((code :initarg :code :reader tool-result-pruner-error-code)
   (message :initarg :message :reader tool-result-pruner-error-message))
  (:documentation
   "Base for every refusal the tool-result pruner authors itself.

CODE is the stable discriminant — `:MISSING-ESTIMATOR', `:SPAN-NOT-LOCATED',
`:NOT-SMALLER' — and MESSAGE the wording the original threw at the same site.")
  (:report (lambda (condition stream)
             (format stream "~a" (tool-result-pruner-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; The refusals
;;; ---------------------------------------------------------------------------

(define-condition tool-result-pruner-config-error (tool-result-pruner-error)
  ()
  (:default-initargs :code :config)
  (:documentation
   "One pruning budget could not be resolved.

Upstream this is a bare `Error' thrown from `config.ts' for a stale key, a
non-integer or out-of-range scalar, or a head + marker + tail budget that does not
fit the threshold.  Its report is the exact text the original threw, which is what
a caller matches with `search'."))

(define-condition missing-estimator-error (tool-result-pruner-error)
  ()
  (:default-initargs
   :code :missing-estimator
   :message
   (concatenate 'string
                "tool-result prune: no token estimator is configured, so the "
                "shadow price of a replacement cannot be stated; build the "
                "service with an :ESTIMATE-MESSAGE function "
                "(@deepseek-ai/dsh-token-meter is not ported)"))
  (:documentation
   "The service was asked to price a shadowed node with no estimator.

Upstream this cannot arise: the service injects `ctx.tokenMeter' and reads its
estimator directly.  This port takes the estimator as an argument, so the absence
is a real state, and it refuses rather than writing a shadow price it cannot
justify."))

(define-condition span-not-located-error (tool-result-pruner-error)
  ()
  (:default-initargs
   :code :span-not-located
   :message "tool-result prune: failed to locate the removed text span")
  (:documentation
   "No text block intersected the removed span, which the budgets make impossible.

Kept as the original's own backstop: a total above the threshold with valid
budgets always removes something, so this reports a corrupted content shape rather
than a caller's error."))

(define-condition not-smaller-error (tool-result-pruner-error)
  ()
  (:default-initargs
   :code :not-smaller
   :message "tool-result prune: replacement must be smaller and within threshold")
  (:documentation
   "The replacement is not smaller than the original, or is still over budget.

Kept as the original's own backstop: config validation fixes the emitted
head + marker + tail budget, so this reports a broken configuration invariant
rather than a caller's error."))
