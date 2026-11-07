;;;; errors.lisp --- the refusals the subagent seam authors itself
;;;;
;;;; Port of `packages/subagent/subagent/src/error.ts' plus the plain throws in
;;;; `depth.ts', `child-agent.ts', `descriptor.ts', `out-of-process.ts',
;;;; `list-children.ts', `continuation.ts', and `continuation-activation.ts',
;;;; and the `RemoteError' refusals of `control.ts' and `index.ts'.
;;;;
;;;; The original reaches for one `SubagentError` carrying a string code, a
;;;; `TypeError' at the depth boundaries, a bare `Error' for descriptor,
;;;; out-of-process, and teardown failures, and a `RemoteError' with a code and
;;;; a details object on the control surface.  Here each family gets a condition
;;;; class on one module root, so a caller routes on a class or on
;;;; SUBAGENT-ERROR-CODE instead of on wording a report happens to carry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class per code, on one root of its own
;;;;     `SubagentError' is one class with a string code; here the base carries
;;;;     the code slot and each code has a subclass whose default initarg is
;;;;     that code, so `handler-case' can name a family.  Codes outside the
;;;;     known vocabulary still build a plain SUBAGENT-ERROR, which is what the
;;;;     original's merge-extensible code string buys.
;;;;   The sentence is reproduced verbatim, carried in a slot
;;;;     The original interpolates the child id, provider name, or path into
;;;;     its diagnostics, and the ported tests assert those substrings, so the
;;;;     rendered sentence is kept whole in a MESSAGE slot rather than rebuilt
;;;;     from parts.  The two slots a caller genuinely reads — the depth error's
;;;;     bounds, the capability that was missing, the provider name that was not
;;;;     found, the control failure's code and details — stay slots.
;;;;   The Remote surface's failures are conditions, not a wire error object
;;;;     `RemoteError' carries a wire code, a message, a details object, and a
;;;;     cause, and is serialized by the RPC layer this port does not have.  A
;;;;     rejection is a CONTROL-REQUEST-ERROR (a malformed payload, with the
;;;;     validation issues) or a CONTROL-REFUSAL-ERROR (an admission failure
;;;;     with the code, message, and details the wire would have carried).
;;;;   `unimplemented-operation-error' is EIKONAL.HARNESS.CORE.AGENT's
;;;;     It is the one refusal shared with the live-agent seam, so it is
;;;;     imported and re-exported rather than redefined.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition subagent-error (harness.error)
  ()
  (:documentation
   "Base for every refusal the subagent seam authors itself.

MESSAGE is the sentence the original threw, kept whole because the ported tests
assert its substrings.  CODE is the stable machine-readable tag the original
carried in its `SubagentError'; a subclass fixes it as a default initarg, and a
code outside the known vocabulary builds a plain SUBAGENT-ERROR.  Both slots, and
the CAUSE chain, live on HARNESS.ERROR — which is what the original's
`SubagentError' extends — so a tool result that classifies or renders failures by
walking HARNESS.ERROR sees this family instead of dropping its code and cause.")
  (:report (lambda (condition stream)
             (write-string (harness.error.message condition) stream))))

(defun subagent-error-message (condition)
  "The sentence CONDITION carries, under this family's own reader name."
  (harness.error.message condition))

(defun subagent-error-code (condition)
  "CONDITION's machine-readable code, under this family's own reader name."
  (harness.error.code condition))

(defmacro define-subagent-failure (name code &optional slots)
  "Define one SUBAGENT-ERROR subclass carrying CODE, with SLOTS.

SLOTS is the extra `(name :reader reader)' pairs the family reads; the MESSAGE
slot every family shares is inherited.  A family with nothing extra of its own
omits the argument.  The definition goes through DEFINE-HARNESS-ERROR, so the
code/registration/report rules are the shared ones rather than a second copy."
  `(define-harness-error ,name (subagent-error)
     (:code ,code)
     ,@slots))

;;; ---------------------------------------------------------------------------
;;; Activation residency
;;; ---------------------------------------------------------------------------

(define-subagent-failure activation-closing-error :activation-closing)
(define-subagent-failure activation-limit-reached-error :activation-limit-reached)
(define-subagent-failure draining-error :draining)
(define-subagent-failure activation-teardown-failed-error :activation-teardown-failed)
(define-subagent-failure duplicate-child-error :duplicate-child)

;;; ---------------------------------------------------------------------------
;;; Authorization and addressing
;;; ---------------------------------------------------------------------------

(define-subagent-failure unauthorized-error :unauthorized)
(define-subagent-failure parent-unavailable-error :parent-unavailable
  ((cause :initarg :cause :initform nil :reader parent-unavailable-error-cause)))
(define-subagent-failure not-resumable-error :not-resumable
  ((cause :initarg :cause :reader not-resumable-error-cause)))
(define-subagent-failure model-does-not-support-images-error :model-does-not-support-images)

;;; ---------------------------------------------------------------------------
;;; Continuation capability
;;; ---------------------------------------------------------------------------

(define-subagent-failure persistence-unavailable-error :persistence-unavailable)
(define-subagent-failure continuation-unavailable-error :continuation-unavailable)
(define-subagent-failure projections-unavailable-error
    :subagent-control-projections-unavailable)
(define-subagent-failure session-store-unavailable-error
    :subagent-control-session-store-unavailable)
(define-subagent-failure query-unavailable-error :subagent-control-query-unavailable)
(define-subagent-failure subagent-cancelled-error :cancelled)

;;; ---------------------------------------------------------------------------
;;; Provider registry and capability preflight
;;; ---------------------------------------------------------------------------

(define-subagent-failure duplicate-provider-error :duplicate-provider)
(define-subagent-failure no-provider-error :no-provider
  ((provider-name :initarg :provider-name :reader no-provider-error-name)))
(define-subagent-failure unsupported-capability-error :unsupported-capability
  ((capability :initarg :capability :reader unsupported-capability-error-capability)))

;;; ---------------------------------------------------------------------------
;;; The delegation-depth boundaries
;;; ---------------------------------------------------------------------------

(define-condition depth-shape-error (error)
  ((message :initarg :message :reader depth-shape-error-message))
  (:documentation
   "A delegation depth is not a non-negative safe integer.

The original throws a `TypeError' from `delegationDepthOf' and
`assertSubagentMaxDepth', and a `RangeError' from `resolveChildDepth' when the
child's depth leaves the safe-integer range.  All three carry a fixed sentence
that names the offending subject, so it is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (depth-shape-error-message condition) stream))))

(define-condition subagent-depth-error (error)
  ((attempted-depth :initarg :attempted-depth :reader subagent-depth-error-attempted-depth)
   (max-depth :initarg :max-depth :reader subagent-depth-error-max-depth))
  (:documentation
   "Starting a child would exceed the requested delegation-depth cap.

The original throws its own `SubagentDepthError' (not a `SubagentError') with the
two bounds as readable properties; they stay slots here, and the rendered
sentence is the original's.")
  (:report (lambda (condition stream)
             (format stream "subagent depth ~a exceeds maxDepth ~a"
                     (subagent-depth-error-attempted-depth condition)
                     (subagent-depth-error-max-depth condition)))))

;;; ---------------------------------------------------------------------------
;;; The descriptor's persisted-payload boundary
;;; ---------------------------------------------------------------------------

(define-condition descriptor-error (error)
  ((message :initarg :message :reader descriptor-error-message))
  (:documentation
   "A persisted `subagent/descriptor' payload or the input to snapshot one does
not match its declared schema.

The original throws a bare `Error' at each check; the rendered sentence names the
offending field and is what a caller matches, so it is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (descriptor-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Out-of-process backend configuration
;;; ---------------------------------------------------------------------------

(define-condition out-of-process-error (error)
  ((message :initarg :message :reader out-of-process-error-message))
  (:documentation
   "An out-of-process backend was configured with an unusable value.

The original throws a bare `Error' from `assertPositiveFinite',
`assertUsableCwd', `validateConfiguredCwd', and `resolveChildCwd'; the prefix,
label, and offending value are already interpolated into the sentence, so it is
kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (out-of-process-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; The browser control surface
;;; ---------------------------------------------------------------------------

(define-condition control-request-error (error)
  ((method :initarg :method :reader control-request-error-method)
   (issues :initarg :issues :reader control-request-error-issues))
  (:documentation
   "A control method's payload failed its schema check.

The original throws `RemoteError('gateway/bad-request', …)' with the Zod issues;
METHOD names the method and ISSUES carries what the validation reported.")
  (:report (lambda (condition stream)
             (format stream "invalid payload for ~a" (control-request-error-method condition)))))

(define-condition control-refusal-error (error)
  ((code :initarg :code :reader control-refusal-error-code)
   (message :initarg :message :reader control-refusal-error-message)
   (details :initarg :details :initform nil :reader control-refusal-error-details)
   (cause :initarg :cause :initform nil :reader control-refusal-error-cause))
  (:documentation
   "A control method was refused after its payload was accepted.

CODE is the wire code the `RemoteError' carried (a `gateway/*' code or one of the
`subagent/*' codes), MESSAGE the sentence, DETAILS the small details object the
wire would have carried, and CAUSE the value whose handling produced the
refusal.")
  (:report (lambda (condition stream)
             (write-string (control-refusal-error-message condition) stream))))
